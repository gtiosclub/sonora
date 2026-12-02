//
//  SessionScorer.swift
//  Sonora
//

import Foundation

/// Applies the Sonora rubric to the pipeline outputs to produce category scores,
/// an overall score, per-sub-metric metrics, and timestamped findings.
///
/// Implemented today (deterministic, no LLM):
///   - Clarity:    filler rate, pace, mumbling, rushed stretches        (transcript)
///   - Confidence: eye contact (if video given), hedging                (video + transcript)
///   - Engaging:   pace variety, vocabulary variety (MATTR), repetition (transcript),
///                 volume variety (if audio given)
///
/// Not yet scored (needs work the codebase doesn't have):
///   - Engaging › gesture use (needs a waist reference joint) and audience hooks (LLM)
/// Content is scored separately by `ContentScorer` (on-device LLM) in `SessionAnalyzer`,
/// since it's async; `score(...)` here leaves `content` nil, and the overall folds it in
/// later via `overall(for:speechType:)` when it's available.
struct SessionScorer {

    struct Result {
        let scores: SessionScores   // content is nil until the LLM layer lands
        let overall: Int            // weighted over the categories we can compute
        let metrics: [Metric]
        let findings: [Finding]
    }

    /// Each sub-metric lands in one of these bands, which map to a 0–100 score
    /// (Good = 100, OK = 60, Needs work = 25). Strict on purpose: an all-"OK"
    /// session lands at 60, so a high score has to be earned.
    private enum Band {
        case good, ok, needsWork
        var score: Double {
            switch self {
            case .good: 100
            case .ok: 60
            case .needsWork: 25
            }
        }
    }

    /// Below this many words there isn't enough speech to judge rate-based metrics
    /// (fillers, hedges, mumbling, vocabulary). Without this, saying almost nothing
    /// gives rates of 0, which would otherwise score as "Good".
    private static let minimumWords = 30

    private let fillerAnalyzer = FillerWordAnalyzer()
    private let hedgeAnalyzer = HedgeAnalyzer()

    func score(
        transcript: Transcript,
        video: VideoPipeline.Result? = nil,
        volume: [VolumeSample]? = nil,
        speechType: SpeechType = .presentation
    ) -> Result {
        let words = transcript.words
        let minutes = Self.spanMinutes(words)
        let tooLittleSpeech = words.count < Self.minimumWords

        var metrics: [Metric] = []
        var findings: [Finding] = []

        // MARK: Clarity

        let fillers = fillerAnalyzer.findFillers(in: words)
        let fillerRate = minutes > 0 ? Double(fillers.count) / minutes : 0
        let fillerBand: Band = tooLittleSpeech ? .needsWork
            : (fillerRate < 1 ? .good : (fillerRate <= 3 ? .ok : .needsWork))
        metrics.append(Metric(name: "Filler rate (per min)", value: fillerRate))
        findings += fillers.map {
            Finding(start: $0.start, duration: 0, message: "Filler word: \"\($0.text)\"",
                    kind: .filler, term: FillerWordAnalyzer.normalize($0.text))
        }

        let wpm = minutes > 0 ? Double(words.count) / minutes : 0
        let paceBand = Self.paceBand(wpm: wpm, speechType: speechType)
        metrics.append(Metric(name: "Pace (wpm)", value: wpm))

        let mumbleRuns = Self.mumblingRuns(words)
        let mumbleRate = minutes > 0 ? Double(mumbleRuns.count) / minutes : 0
        let mumbleBand: Band = tooLittleSpeech ? .needsWork
            : (mumbleRate <= 0.5 ? .good : (mumbleRate <= 1.5 ? .ok : .needsWork))
        metrics.append(Metric(name: "Mumbling runs", value: Double(mumbleRuns.count)))
        findings += mumbleRuns.map {
            Finding(start: $0.start, duration: 0, message: "Unclear / mumbled stretch", kind: .mumble)
        }

        let windows = Self.wpmWindows(words)
        // "Rushed" is relative to the speech type's good pace (presentation/interview
        // 175 wpm, debate 215 wpm), so a debater at a normal debate pace isn't flagged.
        let rushedThreshold = speechType.goodPace.upperBound + 15
        let rushedWindows = windows.enumerated().filter { $0.element > rushedThreshold }
        let rushedBand: Band = rushedWindows.isEmpty ? .good : (rushedWindows.count <= 1 ? .ok : .needsWork)
        metrics.append(Metric(name: "Rushed 30s windows", value: Double(rushedWindows.count)))
        findings += rushedWindows.map { index, windowWPM in
            Finding(start: Double(index) * 30, duration: 30,
                    message: "Rushed here (~\(Int(windowWPM)) wpm)", kind: .rushed)
        }

        let pauses = PauseAnalyzer().findPauses(in: words)
        metrics.append(Metric(name: "Long pauses", value: Double(pauses.count)))
        findings += pauses.map {
            Finding(start: $0.start, duration: $0.duration,
                    message: "Paused for \(String(format: "%.1f", $0.duration)) s", kind: .pause)
        }

        let clarity = Self.average([fillerBand, paceBand, mumbleBand, rushedBand].map(\.score))

        // MARK: Confidence

        var confidenceBands: [Band] = []

        if let video, !video.faces.isEmpty {
            let facing = video.faces.filter { Self.isFacingCamera($0) }.count
            let eyeContact = Double(facing) / Double(video.faces.count) * 100
            let eyeBand: Band = eyeContact > 80 ? .good : (eyeContact >= 65 ? .ok : .needsWork)
            confidenceBands.append(eyeBand)
            metrics.append(Metric(name: "Eye contact (%)", value: eyeContact))

            findings += Self.lookAwayRuns(video.faces).map { start, duration in
                Finding(start: start, duration: duration,
                        message: "Looked away for \(Int(duration)) s", kind: .lookAway)
            }
            if eyeContact < 65 {
                findings.append(Finding(start: 0, duration: video.duration,
                                        message: "Low eye contact overall (\(Int(eyeContact))%)", kind: .lowEyeContact))
            }
        }
        
        if let video, !video.postures.isEmpty {
            let swayPercent = Self.standardDeviation(video.postures.map { Double($0.posture.shoulderMidX) }) * 100
            let averageTilt = Self.average(video.postures.map { abs(Double($0.posture.shoulderTilt)) })

            let postureBand: Band
            if swayPercent < 1.5 && averageTilt < 4 {
                postureBand = .good
            } else if swayPercent > 4 || averageTilt > 8 {
                postureBand = .needsWork
            } else {
                postureBand = .ok
            }
            confidenceBands.append(postureBand)
            metrics.append(Metric(name: "Posture stability", value: swayPercent))

            // Surface a moment when posture needs work, so it shows up in Moments to Review
            // (the score alone doesn't say what to fix). One whole-clip finding, like
            // low-eye-contact, since sway/tilt are aggregate over the session.
            if postureBand == .needsWork {
                let message = swayPercent > 4 ? "Swaying / shifting a lot" : "Leaning to one side"
                findings.append(Finding(start: 0, duration: video.duration, message: message, kind: .posture))
            }
        }

        let hedges = hedgeAnalyzer.findHedges(in: words)
        let hedgeRate = minutes > 0 ? Double(hedges.count) / minutes : 0
        let hedgeBand: Band = tooLittleSpeech ? .needsWork
            : (hedgeRate < 0.5 ? .good : (hedgeRate < 1.5 ? .ok : .needsWork))
        confidenceBands.append(hedgeBand)
        metrics.append(Metric(name: "Hedging (per min)", value: hedgeRate))
        findings += hedges.map {
            Finding(start: $0.start, duration: $0.end - $0.start, message: "Hedged: \"\($0.phrase)\"",
                    kind: .hedge, term: $0.phrase)
        }

        let confidence = Self.average(confidenceBands.map(\.score))

        // MARK: Engaging

        let paceVariety = Self.standardDeviation(windows)
        let varietyBand: Band = paceVariety >= 18 ? .good : (paceVariety >= 10 ? .ok : .needsWork)
        metrics.append(Metric(name: "Pace variety (wpm SD)", value: paceVariety))

        let mattr = Self.mattr(words)
        let mattrBand: Band = tooLittleSpeech ? .needsWork
            : (mattr > 0.75 ? .good : (mattr >= 0.68 ? .ok : .needsWork))
        metrics.append(Metric(name: "Vocabulary (MATTR)", value: mattr))

        let repeatedPhrases = Self.repeatedTrigramPhrases(words)
        let repeats = repeatedPhrases.count
        let repeatBand: Band = repeats == 0 ? .good : (repeats <= 1 ? .ok : .needsWork)
        metrics.append(Metric(name: "Repeated phrases", value: Double(repeats)))
        findings += repeatedPhrases.map {
            Finding(start: $0.start, duration: 0, message: "Repeated phrase: \"\($0.phrase)\" (×\($0.count))",
                    kind: .repetition, term: $0.phrase)
        }

        var engagingBands = [varietyBand, mattrBand, repeatBand]

        // Volume variety: how much loudness moves while speaking (dB SD over 1 s stretches,
        // only inside spoken words). Skipped when there's no audio or under ~10 s of speech.
        if let volume,
           let loudnessVariation = VolumeReportBuilder.speakingLoudnessVariation(samples: volume, words: words) {
            let volumeBand: Band = loudnessVariation >= 5 ? .good : (loudnessVariation >= 3.5 ? .ok : .needsWork)
            engagingBands.append(volumeBand)
            metrics.append(Metric(name: "Volume variety (dB SD)", value: loudnessVariation))
        }

        let engaging = Self.average(engagingBands.map(\.score))

        // MARK: Assemble

        let scores = SessionScores(
            engagement: Self.toInt(engaging),
            confidence: Self.toInt(confidence),
            clarity: Self.toInt(clarity),
            content: nil // not scored until the LLM layer exists
        )

        let overall = Self.overall(
            clarity: clarity, confidence: confidence, engaging: engaging, speechType: speechType
        )

        return Result(
            scores: scores,
            overall: overall,
            metrics: metrics,
            findings: findings.sorted { $0.start < $1.start }
        )
    }

    // MARK: - Overall (weights renormalized over the categories present)

    private static func overall(
        clarity: Double, confidence: Double, engaging: Double, speechType: SpeechType
    ) -> Int {
        let w = speechType.weights
        let weighted = clarity * w.clarity + confidence * w.confidence + engaging * w.engagement
        let totalWeight = w.clarity + w.confidence + w.engagement
        return toInt(totalWeight > 0 ? weighted / totalWeight : 0)
    }

    /// Recomputes the overall from an assembled `SessionScores`, folding in `content`
    /// when it's present and renormalizing over whichever categories have a score.
    /// Used by `SessionAnalyzer` once the async Content score (LLM) arrives.
    /// The one overall-score formula. Every overall in the app (a session, a drill,
    /// trends, and through them the Profile's overall) comes from here.
    static func overall(for scores: SessionScores, speechType: SpeechType) -> Int {
        let w = speechType.weights
        var weighted = Double(scores.clarity) * w.clarity
            + Double(scores.confidence) * w.confidence
            + Double(scores.engagement) * w.engagement
        var totalWeight = w.clarity + w.confidence + w.engagement
        if let content = scores.content {
            weighted += Double(content) * w.content
            totalWeight += w.content
        }
        return toInt(totalWeight > 0 ? weighted / totalWeight : 0)
    }

    // MARK: - Sub-metric helpers

    private static func paceBand(wpm: Double, speechType: SpeechType) -> Band {
        let good = speechType.goodPace
        if good.contains(wpm) { return .good }
        if wpm >= good.lowerBound - 10 && wpm <= good.upperBound + 10 { return .ok }
        return .needsWork
    }

    /// Words per minute for each non-overlapping 30s window.
    private static func wpmWindows(_ words: [TranscriptWord], windowSeconds: Double = 30) -> [Double] {
        guard let last = words.last else { return [] }
        var windows: [Double] = []
        var start = 0.0
        while start < last.end {
            let end = start + windowSeconds
            let count = words.filter { $0.start >= start && $0.start < end }.count
            windows.append(Double(count) * (60.0 / windowSeconds))
            start = end
        }
        return windows
    }

    /// First word of each run of 3+ consecutive words below the confidence threshold.
    private static func mumblingRuns(_ words: [TranscriptWord], threshold: Double = 0.6) -> [TranscriptWord] {
        var runs: [TranscriptWord] = []
        var runStart: Int?
        var runLength = 0

        func closeRun() {
            if let start = runStart, runLength >= 3 { runs.append(words[start]) }
            runStart = nil
            runLength = 0
        }

        for (index, word) in words.enumerated() {
            if (word.confidence ?? 1.0) < threshold {
                if runStart == nil { runStart = index }
                runLength += 1
            } else {
                closeRun()
            }
        }
        closeRun()
        return runs
    }

    private static func isFacingCamera(_ face: VideoPipeline.TimedFace) -> Bool {
        abs(face.face.yaw) <= 15 && abs(face.face.pitch) <= 10
    }

    /// Stretches of `minSeconds`+ where consecutive face readings are turned away.
    /// `faces` skips frames with no face, so spacing isn't fixed: a run starts at its
    /// first away reading and ends at the next reading after it (or its last one).
    private static func lookAwayRuns(
        _ faces: [VideoPipeline.TimedFace], minSeconds: Double = 3
    ) -> [(start: Double, duration: Double)] {
        let sorted = faces.sorted { $0.time < $1.time }
        var runs: [(start: Double, duration: Double)] = []
        var runStart: Double?
        var lastAway = 0.0

        func closeRun(at end: Double) {
            if let start = runStart, end - start >= minSeconds {
                runs.append((start, end - start))
            }
            runStart = nil
        }

        for face in sorted {
            if isFacingCamera(face) {
                closeRun(at: face.time)
            } else {
                if runStart == nil { runStart = face.time }
                lastAway = face.time
            }
        }
        closeRun(at: lastAway)
        return runs
    }

    /// Moving-average type/token ratio over 50-word windows.
    private static func mattr(_ words: [TranscriptWord], window: Int = 50) -> Double {
        let tokens = words.map { FillerWordAnalyzer.normalize($0.text) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return 0 }
        guard tokens.count > window else {
            return Double(Set(tokens).count) / Double(tokens.count)
        }
        var ratios: [Double] = []
        for start in 0...(tokens.count - window) {
            let slice = tokens[start..<start + window]
            ratios.append(Double(Set(slice).count) / Double(window))
        }
        return ratios.reduce(0, +) / Double(ratios.count)
    }

    /// Number of 3-word phrases said 3 or more times.
    private static func repeatedTrigramPhrases(
        _ words: [TranscriptWord]
    ) -> [(phrase: String, count: Int, start: Double)] {
        // Keep each word's start time next to its normalized text, skipping empty ones
        let tokens = words.compactMap { word -> (text: String, start: Double)? in
            let text = FillerWordAnalyzer.normalize(word.text)
            return text.isEmpty ? nil : (text, word.start)
        }
        guard tokens.count >= 3 else { return [] }

        var counts: [String: Int] = [:]
        var firstStart: [String: Double] = [:]
        for i in 0...(tokens.count - 3) {
            let phrase = tokens[i..<i + 3].map { $0.text }.joined(separator: " ")
            counts[phrase, default: 0] += 1
            if firstStart[phrase] == nil { firstStart[phrase] = tokens[i].start }
        }

        return counts
            .filter { $0.value >= 3 }
            .map { (phrase: $0.key, count: $0.value, start: firstStart[$0.key] ?? 0) }
            .sorted { $0.start < $1.start }
    }
    // MARK: - Math helpers

    private static func spanMinutes(_ words: [TranscriptWord]) -> Double {
        guard let first = words.first, let last = words.last, last.end > first.start else { return 0 }
        return (last.end - first.start) / 60
    }

    private static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)
        return variance.squareRoot()
    }

    private static func average(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private static func toInt(_ value: Double) -> Int {
        min(max(Int(value.rounded()), 0), 100)
    }
}

extension SessionScorer {
    /// A saved session's (or drill's) overall, from its stored skill scores.
    static func overall(for score: SessionSkillScore, speechType: SpeechType) -> Int {
        overall(for: score.sessionScores, speechType: speechType)
    }
}

extension SessionSkillScore {
    /// Back to the analyzer's scores. Content saved as 0 means it wasn't scored
    /// (see `SessionScoreMapper`), so it becomes nil.
    var sessionScores: SessionScores {
        SessionScores(engagement: engagement.score, confidence: confidence.score,
                      clarity: clarity.score,
                      content: content.score > 0 ? content.score : nil)
    }
}
