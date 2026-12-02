//
//  TurnBasedDebateModel.swift
//  Sonora
//
//  Runs an AI debate turn by turn, with no live call:
//  - The user's turns are recorded (camera + mic) by `AISessionRecorder`, which is paused
//    the rest of the time, so the clip for feedback holds only the user.
//  - When a user turn ends, its audio is transcribed on the device (`TurnTranscriber`).
//  - On the AI's turns, `DebateReplyWriter` writes what it says from the debate so far,
//    and `DebateVoice` reads it aloud. That text is the AI's side of the transcript.
//
//  Rounds come from `SessionStructure.aiTurns(for: .debate)`; the user is always the
//  Affirmative (side "a") and the AI the Negative. Cross-examination is a back and forth
//  of short exchanges until the round's time runs out.
//

import AVFoundation
import Foundation
import OSLog

@MainActor @Observable
final class TurnBasedDebateModel: AISessionDriver {

    /// What's happening right now.
    enum Phase: Equatable {
        case idle
        case userSpeaking
        case aiThinking
        case aiSpeaking
        case aiFailed(String)
    }

    private(set) var status: AIOpponentViewModel.Status = .idle
    let turns = SessionStructure.aiTurns(for: .debate)
    let userSide: SessionSide = .a
    private(set) var turnIndex = 0
    private(set) var turnStartedAt = Date()
    private(set) var phase: Phase = .idle
    private(set) var isMuted = false
    /// Everything said so far, in order.
    private(set) var history: [DebateLine] = []
    var onFinished: (() -> Void)?

    var turn: SessionTurn { turns[turnIndex] }
    var isAITurn: Bool { turn.floor != userSide }
    var isAISpeaking: Bool { phase == .aiSpeaking }

    @ObservationIgnored private let recorder: AISessionRecorder
    @ObservationIgnored private let voice = DebateVoice()
    @ObservationIgnored private var persona: Persona?
    @ObservationIgnored private var topic: DebateTopic = .aiInEducation
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    /// Transcriptions run one after another, so user lines land in order.
    @ObservationIgnored private var transcriptionChain: Task<Void, Never>?
    /// Resumed when the user taps to end their part of a cross-examination exchange.
    @ObservationIgnored private var userDone: CheckedContinuation<Void, Never>?
    private let log = Logger(subsystem: "Sonora", category: "TurnBasedDebate")

    /// The AI argues against the question.
    private let aiSide = "con"

    init(recorder: AISessionRecorder) {
        self.recorder = recorder
    }

    /// Record and play at the same time, out of the loudspeaker. Call before the recorder
    /// starts its camera, since capture uses the app's audio session as it is.
    static func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
        try session.setActive(true)
    }

    // MARK: - Roles

    private enum Role { case userSpeech, aiSpeech, aiAsks, userAsks }

    private func role(for index: Int) -> Role {
        let turn = turns[index]
        let crossEx = turn.title.hasPrefix("Cross-Examination")
        let aiFloor = turn.floor != userSide
        switch (crossEx, aiFloor) {
        case (true, true): return .aiAsks
        case (true, false): return .userAsks
        case (false, true): return .aiSpeech
        case (false, false): return .userSpeech
        }
    }

    private var name: String { persona?.name ?? "Tuxley" }

    // MARK: - What the screen shows

    var phaseText: String? {
        switch phase {
        case .idle: return nil
        case .userSpeaking:
            switch role(for: turnIndex) {
            case .userSpeech: return "Your speech. \(name) is listening."
            case .aiAsks: return "Answer \(name)'s question, then tap \"Done answering\"."
            case .userAsks: return "Ask your question out loud, then tap \"Done asking\"."
            case .aiSpeech: return nil
            }
        case .aiThinking: return "\(name) is thinking…"
        case .aiSpeaking: return "\(name) is speaking."
        case .aiFailed(let message): return "\(name) couldn't reply: \(message)"
        }
    }

    func turnButtonTitle(finishTitle: String) -> String {
        let last = turnIndex == turns.count - 1
        if phase == .userSpeaking {
            switch role(for: turnIndex) {
            case .aiAsks: return "Done answering"
            case .userAsks: return "Done asking"
            default: return last ? finishTitle : "I'm done · Next round"
            }
        }
        return last ? finishTitle : "Skip to next round"
    }

    func turnButtonTapped() {
        let crossEx = role(for: turnIndex) == .aiAsks || role(for: turnIndex) == .userAsks
        if phase == .userSpeaking && crossEx {
            resumeUserDone()
        } else {
            advance(from: turnIndex)
        }
    }

    var secondaryButtonTitle: String? {
        let crossEx = role(for: turnIndex) == .aiAsks || role(for: turnIndex) == .userAsks
        guard status == .live, crossEx, phase == .userSpeaking else { return nil }
        return turnIndex == turns.count - 1 ? nil : "End this round"
    }

    func secondaryButtonTapped() { advance(from: turnIndex) }

    // MARK: - Flow

    func start(persona: Persona, topic: DebateTopic?) async {
        guard status == .idle else { return }
        self.persona = persona
        self.topic = topic ?? .aiInEducation
        status = .connecting
        // First use downloads the on-device speech model; better now than after turn one.
        do { try await TurnTranscriber().prepare() } catch {
            log.error("Speech model not ready: \(error.localizedDescription, privacy: .public)")
        }
        guard status == .connecting else { return }   // left while it was loading
        status = .live
        turnIndex = 0
        turnStartedAt = Date()
        beginTurn()
    }

    func advance(from index: Int) {
        guard status == .live, index == turnIndex else { return }
        endTurn()
        if turnIndex + 1 < turns.count {
            turnIndex += 1
            turnStartedAt = Date()
            beginTurn()
        } else {
            finish()
        }
    }

    private func finish() {
        guard status == .live else { return }
        status = .finished
        stop()
        onFinished?()
    }

    func stop() {
        endTurn()
        phase = .idle
        if status == .connecting { status = .idle }
    }

    func toggleMute() {
        isMuted.toggle()
    }

    func savedTranscript() async -> [[String: String]] {
        await transcriptionChain?.value
        return history.filter { !$0.text.isEmpty }.map {
            ["speaker": $0.speaker.rawValue, "text": $0.text, "round": $0.roundTitle]
        }
    }

    // MARK: - Turns

    private func beginTurn() {
        let index = turnIndex
        log.debug("Round \(index + 1) of \(self.turns.count): \(self.turn.title, privacy: .public)")
        switch role(for: index) {
        case .userSpeech:
            startUserPart()
        case .aiSpeech:
            turnTask = Task { [weak self] in await self?.runAISpeech(index) }
        case .aiAsks:
            turnTask = Task { [weak self] in await self?.runAIAsks(index) }
        case .userAsks:
            turnTask = Task { [weak self] in await self?.runUserAsks(index) }
        }
    }

    /// Stops whatever this round was doing: the AI's voice, a pending reply, and the
    /// user's recording (whose audio is handed off for transcription).
    private func endTurn() {
        turnTask?.cancel()
        turnTask = nil
        voice.stop()
        if phase == .userSpeaking { endUserPart() }
        resumeUserDone()
    }

    /// An AI speech (constructive or rebuttal); the round ends when it's done.
    private func runAISpeech(_ index: Int) async {
        guard let speech = await aiLine(index, kind: .speech) else { return }
        await say(speech)
        guard !Task.isCancelled else { return }
        advance(from: index)
    }

    /// Cross-examination, AI asking: question, the user's answer, repeat until time's up.
    private func runAIAsks(_ index: Int) async {
        while !Task.isCancelled {
            guard let question = await aiLine(index, kind: .askQuestion) else { return }
            await say(question)
            guard !Task.isCancelled else { return }
            startUserPart()
            await waitForUser()
            guard !Task.isCancelled else { return }
            endUserPart()
        }
    }

    /// Cross-examination, user asking: their question, the AI's answer, repeat.
    private func runUserAsks(_ index: Int) async {
        while !Task.isCancelled {
            startUserPart()
            await waitForUser()
            guard !Task.isCancelled else { return }
            endUserPart()
            guard let answer = await aiLine(index, kind: .answerQuestion) else { return }
            await say(answer)
        }
    }

    // MARK: - The AI's side

    /// Writes the AI's next line once everything the user said has been transcribed.
    /// Nil if the round ended meanwhile or the reply failed (shown on screen).
    private func aiLine(_ index: Int, kind: DebateTurnKind) async -> String? {
        phase = .aiThinking
        await transcriptionChain?.value
        guard !Task.isCancelled, turnIndex == index, let persona else { return nil }

        let remaining = max(30, turn.duration - Date().timeIntervalSince(turnStartedAt))
        do {
            let text = try await DebateReplyWriter().reply(
                persona: persona, topic: topic, aiSide: aiSide, roundTitle: turn.title,
                kind: kind, roundSeconds: remaining, history: history)
            guard !Task.isCancelled, turnIndex == index else { return nil }
            history.append(DebateLine(speaker: .ai, roundTitle: turn.title, text: text))
            return text
        } catch {
            guard !Task.isCancelled else { return nil }
            log.error("Reply failed: \(error.localizedDescription, privacy: .public)")
            phase = .aiFailed(error.localizedDescription)
            return nil
        }
    }

    private func say(_ text: String) async {
        guard let persona else { return }
        phase = .aiSpeaking
        do {
            try await voice.speak(text, voice: persona.voice)
        } catch {
            guard !Task.isCancelled else { return }
            // The text is still in the transcript; the debate goes on without the audio.
            log.error("Voice failed: \(error.localizedDescription, privacy: .public)")
            phase = .aiFailed(error.localizedDescription)
            try? await Task.sleep(for: .seconds(2))
        }
    }

    // MARK: - The user's side

    private func startUserPart() {
        phase = .userSpeaking
        recorder.resumeUser()
    }

    /// Pauses the recording and transcribes the audio of the part that just ended.
    private func endUserPart() {
        guard phase == .userSpeaking else { return }
        phase = .idle
        let round = turn.title
        let previous = transcriptionChain

        // Ask for the audio now (not inside the task), so the pause is in order with the
        // next resume.
        let (segment, delivered) = AsyncStream<URL?>.makeStream()
        recorder.pauseUser { url in delivered.yield(url); delivered.finish() }

        transcriptionChain = Task { [weak self] in
            var url: URL?
            for await value in segment { url = value }
            var text = ""
            if let url {
                do { text = try await TurnTranscriber().transcribe(fileURL: url) } catch {
                    self?.log.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
                }
                try? FileManager.default.removeItem(at: url)
            }
            await previous?.value
            self?.history.append(DebateLine(
                speaker: .user, roundTitle: round,
                text: text.isEmpty ? "(The user didn't say anything that could be heard.)" : text))
        }
    }

    private func waitForUser() async {
        guard !Task.isCancelled else { return }
        await withCheckedContinuation { userDone = $0 }
    }

    private func resumeUserDone() {
        userDone?.resume()
        userDone = nil
    }
}
