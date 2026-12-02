//
//  SessionAnalyzer.swift
//  Sonora
//

import Foundation

/// Coordinates the full analysis for one recording: runs the speech and video
/// pipelines, then applies the rubric. The presentation layer calls this instead
/// of wiring the pipelines and scorer together itself.
struct SessionAnalyzer {

    struct Result {
        let transcript: Transcript
        let report: AnalysisReport   // scores + metrics + findings + summary
        let overall: Int
        /// Length of the analyzed clip (the video's duration), so the UI shows the real
        /// session length instead of guessing from the last transcribed word. Defaults
        /// to 0 for callers that rebuild a Result without the media (stored/offline).
        var duration: TimeInterval = 0
    }

    /// Coarse milestones reported via `onProgress`, so a loading bar can advance on
    /// real signals. The speech + video pipelines run concurrently, so they're folded
    /// into one `analyzing` stage rather than reported separately (their steps would
    /// interleave and can't form a monotonic bar). `scoring` (the on-device Content
    /// model) and `finishing` (the coaching summary) are the serial LLM tails.
    enum Stage { case analyzing, scoring, finishing }

    /// Runs the speech pipeline (required) and video pipeline (best-effort), then
    /// scores the result, folds in the on-device Content score, and adds a coaching
    /// summary when available. Throws if transcription fails.
    func analyze(
        videoURL: URL,
        speechType: SpeechType,
        onProgress: @MainActor (Stage) -> Void = { _ in }
    ) async throws -> Result {
        onProgress(.analyzing)
        async let speechTask = SpeechPipeline().run(videoURL: videoURL)
        async let visualsTask = VideoPipeline().run(videoURL: videoURL)

        let speech = try await speechTask
        let video = try? await visualsTask
        return await scoreWithContent(transcript: speech.transcript, video: video,
                                      volumeSamples: speech.volumeSamples,
                                      speechType: speechType, onProgress: onProgress)
    }

    /// Cache-aware variant: reuses the session's stored transcript when one exists,
    /// skipping audio extraction + Deepgram. On a cache miss it transcribes live and
    /// saves the transcript for next time. The video pipeline still runs either way.
    /// Throws only if a fresh transcription is needed and fails.
    func analyze(
        videoURL: URL,
        speechType: SpeechType,
        sessionID: String,
        transcriptStore: TranscriptStore = TranscriptStore(),
        userID: String? = nil,
        onProgress: @MainActor (Stage) -> Void = { _ in }
    ) async throws -> Result {
        // TEMP timing: confirms which phase is slow if a long clip exceeds the budget.
        let clock = Date()
        func lap(_ label: String) { print("⏱️TIMING \(label): \(String(format: "%.1f", Date().timeIntervalSince(clock)))s elapsed") }

        onProgress(.analyzing)
        async let visualsTask = VideoPipeline().run(videoURL: videoURL)

        let transcript: Transcript
        var volumeSamples: [VolumeSample] = []
        if let cached = try? await transcriptStore.load(sessionID: sessionID, userID: userID) {
            transcript = cached
            lap("transcript (cache hit)")
            // No Deepgram pass means no audio from SpeechPipeline, so measure volume here.
            volumeSamples = await Self.volumeSamples(videoURL: videoURL) ?? []
        } else {
            let speech = try await SpeechPipeline().run(videoURL: videoURL)
            transcript = speech.transcript
            volumeSamples = speech.volumeSamples
            lap("transcript (live Deepgram)")
            // Best-effort cache; a write failure shouldn't fail the analysis.
            try? await transcriptStore.save(transcript, sessionID: sessionID, userID: userID)
        }

        let video = try? await visualsTask
        lap("video pipeline done (\(video?.frameCount ?? -1) frames)")
        let result = await scoreWithContent(transcript: transcript, video: video,
                                            volumeSamples: volumeSamples,
                                            speechType: speechType, onProgress: onProgress)
        lap("scoring + LLM done (total)")
        return result
    }

    /// Deterministic scoring, the async on-device Content score folded in (recomputing
    /// the overall to include it), then a coaching summary built from the final report.
    /// Content and summary stay empty when the on-device model is unavailable.
    private func scoreWithContent(
        transcript: Transcript,
        video: VideoPipeline.Result?,
        volumeSamples: [VolumeSample] = [],
        speechType: SpeechType,
        onProgress: @MainActor (Stage) -> Void = { _ in }
    ) async -> Result {
        let base = score(transcript: transcript, video: video,
                         volumeSamples: volumeSamples, speechType: speechType)

        onProgress(.scoring)
        let scores: SessionScores
        let overall: Int
        if let content = await ContentScorer().score(transcript: transcript, speechType: speechType) {
            scores = SessionScores(
                engagement: base.report.scores.engagement,
                confidence: base.report.scores.confidence,
                clarity: base.report.scores.clarity,
                content: content
            )
            overall = SessionScorer.overall(for: scores, speechType: speechType)
        } else {
            scores = base.report.scores
            overall = base.overall
        }

        // Result.report is a let, so set the summary on the report before wrapping.
        var report = AnalysisReport(
            scores: scores,
            summary: "",
            metrics: base.report.metrics,
            findings: base.report.findings
        )
        onProgress(.finishing)
        report.summary = await SummaryGenerator().generate(from: report, overall: overall) ?? ""

        return Result(transcript: base.transcript, report: report, overall: overall, duration: base.duration)
    }

    /// Scores an already-decoded transcript (e.g. the offline fixture path).
    func score(
        transcript: Transcript,
        video: VideoPipeline.Result? = nil,
        volumeSamples: [VolumeSample] = [],
        speechType: SpeechType
    ) -> Result {
        // Volume feeds the Engaging score's volume variety; an empty array leaves it out.
        let scoring = SessionScorer().score(transcript: transcript, video: video,
                                            volume: volumeSamples.isEmpty ? nil : volumeSamples,
                                            speechType: speechType)

        var metrics = scoring.metrics
        var findings = scoring.findings
        // Volume findings: only quiet-while-speaking stretches (so natural pauses aren't
        // flagged). Skipped when there are no samples (cache hit / offline fixture path).
        if !volumeSamples.isEmpty {
            let volume = VolumeReportBuilder.speechOverlappingReport(
                samples: volumeSamples, words: transcript.words)
            metrics += volume.metrics
            findings = (findings + volume.findings).sorted { $0.start < $1.start }
        }

        let report = AnalysisReport(
            scores: scoring.scores,
            summary: "",
            metrics: metrics,
            findings: findings
        )
        let duration = video?.duration ?? (transcript.words.last?.end ?? 0)
        return Result(transcript: transcript, report: report, overall: scoring.overall, duration: duration)
    }

    /// Loudness readings for the recording's audio, for the cache-hit path (a live
    /// transcription gets them from `SpeechPipeline` instead). Best-effort like the video
    /// pipeline: if the audio can't be extracted or read, this returns nil and the
    /// volume metrics/findings are simply left out.
    private static func volumeSamples(videoURL: URL) async -> [VolumeSample]? {
        guard let audioURL = try? await AudioExtractor.extractAudio(from: videoURL) else { return nil }
        defer { try? FileManager.default.removeItem(at: audioURL) }
        // Decoding the whole clip is blocking work, so keep it off the main actor.
        return try? await Task.detached(priority: .userInitiated) {
            try VolumeAnalyzer().analyze(audioURL: audioURL)
        }.value
    }
}
