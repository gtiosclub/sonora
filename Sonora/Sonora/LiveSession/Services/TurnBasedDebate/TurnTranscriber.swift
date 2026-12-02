//
//  TurnTranscriber.swift
//  Sonora
//
//  Turn-based AI debate, step 1: turns the user's recorded turn into text so the AI
//  can reply to what they actually said. Runs on-device with Apple's SpeechTranscriber
//  (free and fast, no network). Deepgram still does the word-timed transcript used for
//  the final feedback; this text only feeds the AI's next reply.
//

import AVFoundation
import Foundation
import Speech

nonisolated struct TurnTranscriber {

    enum TranscriberError: LocalizedError {
        case unsupportedLocale
        case noAudio

        var errorDescription: String? {
            switch self {
            case .unsupportedLocale: "On-device transcription isn't available for English on this device."
            case .noAudio: "The recording has no audio to transcribe."
            }
        }
    }

    var locale = Locale(identifier: "en-US")

    /// Downloads the on-device speech model if it isn't installed yet. Call this when a
    /// debate starts so the first turn doesn't wait on a download.
    func prepare() async throws {
        let transcriber = try makeTranscriber()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    /// The text of everything said in `fileURL` (audio, or a video with an audio track).
    /// Returns "" when nothing was said.
    func transcribe(fileURL: URL) async throws -> String {
        try await prepare()
        let transcriber = try makeTranscriber()
        // `Speech.` because the app has its own `SpeechAnalyzer` (the filler/hedge analysis).
        let analyzer = Speech.SpeechAnalyzer(modules: [transcriber])

        // Collect results while the analyzer reads the file.
        let collector = Task {
            var pieces: [String] = []
            for try await result in transcriber.results {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { pieces.append(text) }
            }
            return pieces.joined(separator: " ")
        }

        let audioURL = try await Self.audioFile(for: fileURL)
        defer { if audioURL != fileURL { try? FileManager.default.removeItem(at: audioURL) } }
        let file = try AVAudioFile(forReading: audioURL)
        guard file.length > 0 else { throw TranscriberError.noAudio }

        if let lastSample = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: lastSample)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value
    }

    private func makeTranscriber() throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable else { throw TranscriberError.unsupportedLocale }
        return SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    }

    /// `AVAudioFile` can't open a video, so pull the audio out of one first.
    private static func audioFile(for url: URL) async throws -> URL {
        let videoTracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        return videoTracks.isEmpty ? url : try await AudioExtractor.extractAudio(from: url)
    }
}
