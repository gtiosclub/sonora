//
//  OnDeviceTranscriber.swift
//  Sonora
//
//  Offline fallback for Deepgram: transcribes a recording on the phone with Apple's
//  SpeechTranscriber and returns the same word-timed `Transcript` the scoring uses.
//  Used for drills when Deepgram can't be reached (see `SpeechPipeline`).
//
//  Differences from Deepgram worth knowing: Apple's model tends to leave out "um" and
//  "uh", so filler counts run low, and it reports a time range per word but no
//  per-word confidence on every run.
//

import AVFoundation
import Foundation
import OSLog
import Speech

nonisolated struct OnDeviceTranscriber {

    enum TranscriberError: LocalizedError {
        case noAudio

        var errorDescription: String? {
            switch self {
            case .noAudio: "The recording has no audio to transcribe."
            }
        }
    }

    var locale = Locale(identifier: "en-US")
    private static let log = Logger(subsystem: "Sonora", category: "Speech")

    /// Downloads the on-device speech model if it isn't installed yet. Needs the network
    /// the first time, so call it while online (e.g. when a drill opens) to have the
    /// model ready if a later analysis has to run offline.
    func prepare() async throws {
        try await install(makeModule().module)
    }

    /// Word-timed transcript of an audio file (not a video: extract the audio first).
    func transcribe(audioURL: URL) async throws -> Transcript {
        let (module, results) = try makeModule()
        // Throws offline if the model was never downloaded; nothing else here needs the network.
        try await install(module)
        // `Speech.` because the app has its own `SpeechAnalyzer` (the filler/hedge analysis).
        let analyzer = Speech.SpeechAnalyzer(modules: [module])

        let collector = Task {
            var words: [TranscriptWord] = []
            for try await text in results {
                words += Self.words(in: text)
            }
            return words
        }

        let file = try AVAudioFile(forReading: audioURL)
        guard file.length > 0 else { throw TranscriberError.noAudio }

        // Each model takes particular formats (Dictation rejects the recording's own), so
        // convert the audio to the one it asks for and feed it in as buffers.
        let bestFormat = await Speech.SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        Self.log.notice("""
            On-device transcription with \(String(describing: type(of: module)), privacy: .public): \
            recording \(file.processingFormat.description, privacy: .public), \
            model wants \(bestFormat?.description ?? "nil", privacy: .public)
            """)
        if let format = bestFormat {
            let (input, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            for buffer in try Self.convert(file, to: format) {
                continuation.yield(AnalyzerInput(buffer: buffer))
            }
            continuation.finish()
            try await analyzer.start(inputSequence: input)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } else if let lastSample = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: lastSample)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let words = try await collector.value.sorted { $0.start < $1.start }
        return Transcript(words: words)
    }

    /// The whole file in `format` (sample rate, sample type, channels), as buffers.
    /// A 2-minute drill at 16 kHz is under 4 MB, so it's fine to hold in memory.
    private static func convert(_ file: AVAudioFile, to format: AVAudioFormat) throws -> [AVAudioPCMBuffer] {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else {
            throw TranscriberError.noAudio
        }
        let ratio = format.sampleRate / file.processingFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(input.frameCapacity) * ratio) + 1024
        var reachedEnd = false
        var buffers: [AVAudioPCMBuffer] = []

        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outputCapacity) else { break }
            var conversionError: NSError?
            let status = converter.convert(to: buffer, error: &conversionError) { _, inputStatus in
                if !reachedEnd {
                    do { try file.read(into: input, frameCount: input.frameCapacity) } catch { input.frameLength = 0 }
                    reachedEnd = input.frameLength == 0
                }
                guard !reachedEnd else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return input
            }
            if let conversionError { throw conversionError }
            if buffer.frameLength > 0 { buffers.append(buffer) }
            if status == .endOfStream || status == .error { break }
        }
        return buffers
    }

    /// `SpeechTranscriber` (the newer, more accurate model) where the device supports it,
    /// otherwise `DictationTranscriber`, which runs on more devices (and the simulator).
    private func makeModule() throws -> (module: any SpeechModule, results: AsyncThrowingStream<AttributedString, Error>) {
        if SpeechTranscriber.isAvailable {
            let transcriber = SpeechTranscriber(locale: locale,
                                                transcriptionOptions: [],
                                                reportingOptions: [],
                                                attributeOptions: [.audioTimeRange, .transcriptionConfidence])
            return (transcriber, Self.texts(transcriber.results) { $0.text })
        }
        let transcriber = DictationTranscriber(locale: locale,
                                               contentHints: [],
                                               transcriptionOptions: [],
                                               reportingOptions: [],
                                               attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        return (transcriber, Self.texts(transcriber.results) { $0.text })
    }

    private func install(_ module: any SpeechModule) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }

    /// Erases the two transcribers' result types to a stream of their text.
    private static func texts<S: AsyncSequence & Sendable>(
        _ results: S, _ text: @escaping @Sendable (S.Element) -> AttributedString
    ) -> AsyncThrowingStream<AttributedString, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await result in results { continuation.yield(text(result)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Splits one result into timed words. Each timed run is usually one word; a run that
    /// holds several gets its time range shared out by character count.
    private static func words(in text: AttributedString) -> [TranscriptWord] {
        var words: [TranscriptWord] = []
        for run in text.runs {
            guard let range = run.audioTimeRange else { continue }
            let pieces = String(text[run.range].characters)
                .split(whereSeparator: \.isWhitespace)
                .map(normalized)
                .filter { !$0.isEmpty }
            guard !pieces.isEmpty else { continue }

            let start = range.start.seconds
            let duration = max(range.duration.seconds, 0)
            let totalCharacters = Double(pieces.reduce(0) { $0 + $1.count })
            var offset = 0.0
            for piece in pieces {
                let share = duration * Double(piece.count) / totalCharacters
                words.append(TranscriptWord(text: piece,
                                            start: start + offset,
                                            end: start + offset + share,
                                            confidence: run.transcriptionConfidence))
                offset += share
            }
        }
        return words
    }

    /// Matches Deepgram's `word` field: lowercase, no surrounding punctuation.
    private static func normalized<S: StringProtocol>(_ word: S) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
    }
}
