import Foundation
let lowVolumeThreshold: Double = 0.05
let minLowVolumeDuration: TimeInterval = 0.5
struct VolumeReportBuilder {
    struct LowVolumeRun: Equatable {
        let start: TimeInterval
        let duration: TimeInterval
    }
    func buildReport(from samples: [VolumeSample]) -> (metrics: [Metric], findings: [Finding]) {
        guard !samples.isEmpty else { return ([], []) }
        let (mean, stdDev) = Self.statistics(of: samples.map(\.rms))
        let metrics = [
            makeMetric(name: "Average volume", value: mean),
            makeMetric(name: "Volume variation", value: stdDev),
        ]
        let findings = Self.lowVolumeRuns(in: samples).map {
            makeFinding(start: $0.start, duration: $0.duration, message: "Volume dropped")
        }
        return (metrics, findings)
    }
    static func statistics(of values: [Double]) -> (mean: Double, stdDev: Double) {
        guard !values.isEmpty else { return (0, 0) }
        let count = Double(values.count)
        let mean = values.reduce(0, +) / count
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / count
        return (mean, variance.squareRoot())
    }
    /// How much the speaker's loudness moves while they're talking: the standard deviation,
    /// in decibels, of their loudness over 1 s stretches. A flat, monotone delivery scores
    /// low; leaning into key points and easing off between them scores higher.
    ///
    /// Only audio inside a transcript word is counted, so pauses, the gaps between words
    /// and (in a call) the other person's turn don't read as "variety". Using decibels makes
    /// the number independent of mic gain: a quiet mic and a loud one give the same result
    /// for the same delivery. Returns nil when there's under ~10 s of speech to measure.
    static func speakingLoudnessVariation(
        samples: [VolumeSample],
        words: [TranscriptWord],
        chunkSeconds: TimeInterval = 1,
        minimumChunks: Int = 10
    ) -> Double? {
        guard !samples.isEmpty, !words.isEmpty, chunkSeconds > 0 else { return nil }

        // Keep only analyzer windows that start inside a spoken word. Both lists are in
        // time order, so one pass with a moving word index is enough.
        let spokenWords = words.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var wordIndex = 0
        var sumOfSquares: [Int: Double] = [:]
        var counts: [Int: Int] = [:]
        for sample in samples.sorted(by: { $0.timestamp < $1.timestamp }) {
            while wordIndex < spokenWords.count && spokenWords[wordIndex].end <= sample.timestamp {
                wordIndex += 1
            }
            guard wordIndex < spokenWords.count, spokenWords[wordIndex].start <= sample.timestamp else { continue }

            // Combine the short windows into one loudness per stretch (power average).
            let chunk = Int(sample.timestamp / chunkSeconds)
            sumOfSquares[chunk, default: 0] += sample.rms * sample.rms
            counts[chunk, default: 0] += 1
        }

        // Skip stretches with only a sliver of speech (under ~0.1 s): too little to measure.
        let usable = counts.filter { $0.value >= 4 }
        guard usable.count >= minimumChunks else { return nil }

        let decibels = usable.map { index, count in
            let rms = (sumOfSquares[index, default: 0] / Double(count)).squareRoot()
            return 20 * log10(max(rms, 1e-6))   // floor avoids log(0) on digital silence
        }
        return statistics(of: decibels).stdDev
    }

    static func lowVolumeRuns(in samples: [VolumeSample]) -> [LowVolumeRun] {
        guard !samples.isEmpty else { return [] }
        let sampleInterval: TimeInterval = samples.count > 1
            ? (samples[samples.count - 1].timestamp - samples[0].timestamp) / Double(samples.count - 1)
            : 0
        var runs: [LowVolumeRun] = []
        var runStartIndex: Int?
        func closeRun(endingBefore endIndex: Int) {
            guard let startIndex = runStartIndex else { return }
            let start = samples[startIndex].timestamp
            let end = endIndex < samples.count
                ? samples[endIndex].timestamp
                : samples[samples.count - 1].timestamp + sampleInterval
            let duration = end - start
            if duration > minLowVolumeDuration {
                runs.append(LowVolumeRun(start: start, duration: duration))
            }
            runStartIndex = nil
        }
        for (index, sample) in samples.enumerated() {
            if sample.rms < lowVolumeThreshold {
                if runStartIndex == nil { runStartIndex = index }
            } else {
                closeRun(endingBefore: index)
            }
        }
        closeRun(endingBefore: samples.count)
        return runs
    }
    /// Low-volume runs that overlap spoken words — i.e. the person was quiet *while
    /// speaking*, not just silent between sentences (RMS is near zero in any pause, so
    /// without this filter every natural pause would be flagged as "volume dropped").
    static func speechOverlappingReport(
        samples: [VolumeSample], words: [TranscriptWord]
    ) -> (metrics: [Metric], findings: [Finding]) {
        guard !samples.isEmpty else { return ([], []) }
        let (mean, stdDev) = statistics(of: samples.map(\.rms))
        let metrics = [
            Metric(name: "Average volume", value: mean),
            Metric(name: "Volume variation", value: stdDev),
        ]
        let findings = lowVolumeRuns(in: samples)
            .filter { run in
                let lo = run.start, hi = run.start + run.duration
                return words.contains { $0.start < hi && $0.end > lo }
            }
            .map { Finding(start: $0.start, duration: $0.duration,
                           message: "Volume dropped while speaking", kind: .volume) }
        return (metrics, findings)
    }

    private func makeMetric(name: String, value: Double) -> Metric {
        Metric(name: name, value: value)
    }
    private func makeFinding(start: TimeInterval, duration: TimeInterval, message: String) -> Finding {
        Finding(start: start, duration: duration, message: message)
    }
}
