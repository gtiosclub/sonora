//
//  DebateVoice.swift
//  Sonora
//
//  Turn-based AI debate, step 3: reads the AI's reply aloud with OpenAI text-to-speech
//  in the persona's voice. The user's mic isn't recording while this plays, so the AI's
//  voice never ends up in the user's clip and there's no echo to cut it off.
//

import AVFoundation
import Foundation

@MainActor
@Observable
final class DebateVoice: NSObject, AVAudioPlayerDelegate {

    enum VoiceError: LocalizedError {
        case missingKey
        case badResponse(status: Int, body: String)

        var errorDescription: String? {
            switch self {
            case .missingKey: "No OpenAI key set. Add OPENAI_API_KEY to Shared/Secrets.plist."
            case .badResponse(let status, _): "The AI's voice couldn't be loaded (error \(status))."
            }
        }
    }

    nonisolated static let model = "gpt-4o-mini-tts"
    /// Voices the speech endpoint accepts; a persona with any other voice falls back.
    nonisolated static let voices: Set<String> = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova",
                                      "onyx", "sage", "shimmer", "verse", "marin", "cedar"]

    @ObservationIgnored var apiKey: String = Secrets.openAIAPIKey

    private var player: AVAudioPlayer?
    /// True from the start of `speak` until it ends, including the gaps between chunks.
    private(set) var isSpeaking = false
    @ObservationIgnored private var finished: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var stopRequested = false

    /// Reads `text` aloud and returns when it's done (or `stop()` is called).
    /// `onStart` runs once, when the first audio starts playing.
    ///
    /// A full speech takes several seconds to synthesize, so it's split into chunks: the
    /// first (a sentence or two) is fetched and starts playing right away, and each next
    /// chunk is fetched while the current one plays.
    func speak(_ text: String, voice: String, style: String? = nil,
               onStart: (() -> Void)? = nil) async throws {
        stop()
        stopRequested = false
        isSpeaking = true
        defer { isSpeaking = false }

        let key = apiKey
        let chunks = Self.chunks(of: text)
        guard !chunks.isEmpty else { return }

        var next: Task<Data, Error>? = Task { try await Self.audio(for: chunks[0], voice: voice, style: style, key: key) }
        for index in chunks.indices {
            guard let current = next else { break }
            let audio: Data
            do { audio = try await current.value } catch { if stopRequested { return }; throw error }
            next = index + 1 < chunks.count
                ? Task { [chunk = chunks[index + 1]] in try await Self.audio(for: chunk, voice: voice, style: style, key: key) }
                : nil
            if stopRequested { next?.cancel(); return }
            if index == 0 { onStart?() }
            try await play(audio)
            if stopRequested { next?.cancel(); return }
        }
    }

    /// Splits `text` into sentence-aligned chunks: a short first one (so playback starts
    /// fast), then longer ones (fewer requests and fewer seams in the voice).
    nonisolated static func chunks(of text: String, first: Int = 160, rest: Int = 450) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty {
                sentences.append(sentence)
            }
        }
        var chunks: [String] = []
        var current = ""
        for sentence in sentences {
            let limit = chunks.isEmpty ? first : rest
            if !current.isEmpty && current.count + sentence.count + 1 > limit {
                chunks.append(current)
                current = sentence
            } else {
                current = current.isEmpty ? sentence : current + " " + sentence
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Fetches the spoken audio (mp3) for one piece of text.
    nonisolated static func audio(for text: String, voice: String, style: String? = nil, key: String) async throws -> Data {
        guard !key.isEmpty else { throw VoiceError.missingKey }

        var body: [String: Any] = [
            "model": Self.model,
            "input": text,
            "voice": Self.voices.contains(voice) ? voice : "marin",
            "response_format": "mp3",
        ]
        if let style { body["instructions"] = style }

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200 else {
            throw VoiceError.badResponse(status: status, body: String(decoding: data.prefix(500), as: UTF8.self))
        }
        return data
    }

    /// Plays one chunk through the loudspeaker and returns when it finishes (or is stopped).
    private func play(_ audio: Data) async throws {
        let session = AVAudioSession.sharedInstance()
        // In a debate the session is already set up to record and play (the camera's mic
        // stays live between turns); switching to playback-only would stop the capture.
        if session.category != .playAndRecord {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        }

        let player = try AVAudioPlayer(data: audio)
        player.delegate = self
        self.player = player
        await withCheckedContinuation { continuation in
            finished = continuation
            if !player.play() { finish() }
        }
    }

    /// Stops playback early (e.g. the user skips the AI's turn).
    func stop() {
        stopRequested = true
        player?.stop()
        finish()
    }

    private func finish() {
        player = nil
        finished?.resume()
        finished = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finish() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.finish() }
    }
}
