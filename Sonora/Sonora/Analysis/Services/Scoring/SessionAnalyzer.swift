//
//  SessionAnalyzer.swift
//  Sonora
//

import Foundation

/// Coordinates the full analysis for one recording: runs the speech and video
/// pipelines, then applies the rubric.
struct SessionAnalyzer {

    struct Result {
        let transcript: Transcript
        let report: AnalysisReport   // scores + metrics + findings + summary
        let overall: Int
        /// Analyzed clip length. Defaults to 0 for stored/offline rebuilds.
        var duration: TimeInterval = 0
        /// Transcribed on the phone because Deepgram was unreachable (filler counts run low).
        var transcribedOnDevice = false
    }

    /// Coarse progress-bar milestones. Speech + video run concurrently, so they fold
    /// into one `analyzing` stage; `scoring` and `finishing` are the serial LLM tails.
    enum Stage { case analyzing, scoring, finishing }

    /// Runs the speech pipeline (required) and video pipeline (best-effort), scores
    /// the result, folds in the on-device Content score, and adds a coaching summary.
    /// `onDeviceFallback`: transcribe on the phone if Deepgram can't be reached (drills).
    func analyze(
        videoURL: URL,
        speechType: SpeechType,
        onDeviceFallback: Bool = false,
        onProgress: @MainActor (Stage) -> Void = { _ in }
    ) async throws -> Result {
        onProgress(.analyzing)
        async let speechTask = SpeechPipeline().run(videoURL: videoURL, onDeviceFallback: onDeviceFallback)
        async let visualsTask = VideoPipeline().run(videoURL: videoURL)

        let speech = try await speechTask
        let video = try? await visualsTask
        var result = await scoreWithContent(transcript: speech.transcript, video: video,
                                            volumeSamples: speech.volumeSamples,
                                            speechType: speechType, onProgress: onProgress)
        result.transcribedOnDevice = speech.transcribedOnDevice
        return result
    }

    /// Cache-aware variant: reuses the session's stored transcript when one exists,
    /// skipping audio extraction + Deepgram. On a miss it transcribes live and caches
    /// the result. The video and volume passes run either way.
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
        async let volumeTask = Self.volumeSamples(videoURL: videoURL)

        let transcript: Transcript
        if let cached = try? await transcriptStore.load(sessionID: sessionID, userID: userID) {
            transcript = cached
            lap("transcript (cache hit)")
        } else {
            let speech = try await SpeechPipeline().run(videoURL: videoURL)
            transcript = speech.transcript
            lap("transcript (live Deepgram)")
            // Best-effort cache; a write failure shouldn't fail the analysis.
            try? await transcriptStore.save(transcript, sessionID: sessionID, userID: userID)
        }

        let video = try? await visualsTask
        lap("video pipeline done (\(video?.frameCount ?? -1) frames)")
        let volume = await volumeTask ?? []
        let result = await scoreWithContent(transcript: transcript, video: video,
                                            volumeSamples: volume,
                                            speechType: speechType, onProgress: onProgress)
        lap("scoring + LLM done (total)")
        return result
    }

    /// Deterministic scoring, the async on-device Content score folded in, then a
    /// coaching summary. Content and summary stay empty when the model is unavailable.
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
        let scoring = SessionScorer().score(transcript: transcript, video: video,
                                            volume: volumeSamples, speechType: speechType)

        var metrics = scoring.metrics
        let findings = scoring.findings
        // Volume metrics only: "Volume dropped" moments are left out of Moments to Review.
        // Volume still counts toward the Engaging score (volume variety, in SessionScorer).
        // Skipped when there are no samples (cache hit / offline fixture).
        if !volumeSamples.isEmpty {
            let volume = VolumeReportBuilder.speechOverlappingReport(
                samples: volumeSamples, words: transcript.words)
            metrics += volume.metrics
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

    /// Loudness readings for the clip's audio, feeding the Engaging score's volume
    /// variety. Best-effort: returns nil if the audio can't be extracted or read.
    /// Extracts its own audio so it also works on cache hits (no SpeechPipeline pass).
    private static func volumeSamples(videoURL: URL) async -> [VolumeSample]? {
        guard let audioURL = try? await AudioExtractor.extractAudio(from: videoURL) else { return nil }
        defer { try? FileManager.default.removeItem(at: audioURL) }
        // Decoding the whole clip is blocking work, so keep it off the main actor.
        return try? await Task.detached(priority: .userInitiated) {
            try VolumeAnalyzer().analyze(audioURL: audioURL)
        }.value
    }
}
