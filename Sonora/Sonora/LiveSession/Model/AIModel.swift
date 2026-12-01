//
//  AIModel.swift
//  Sonora
//

//  Runs a live voice debate against an AI persona over the OpenAI Realtime API.
//  The user is always side "a" (Affirmative) and the AI side "b" (Negative), and
//  the turns come from `SessionStructure`, the same schedule human debates use.
//
//  How the AI follows the format:
//  - User speeches: the AI hears everything but auto-replies are off, so it stays quiet.
//  - AI speeches: a hidden moderator note asks for the speech; the turn advances
//    by itself once the AI finishes talking.
//  - Cross-examinations: auto-replies are on, so it's a natural back and forth.
//

import Foundation
import RealtimeAPI

@MainActor @Observable
final class AIOpponentViewModel {
    enum Status: Equatable {
        case idle, connecting, live, finished
        case failed(String)
    }

    /// One line of the on-screen transcript.
    struct Line: Identifiable, Equatable {
        let id: String
        let isAI: Bool
        let text: String
    }

    /// Change this one line to switch realtime models (must match RealtimeKeyService).
    static let model: Model = .gptRealtimeMini

    private(set) var conversation: Conversation?   // holds the live session + transcript
    var errorMessage: String?                       // surfaces any failure to the UI

    private(set) var status: Status = .idle
    let turns = SessionStructure.turns(for: .debate)
    let userSide: SessionSide = .a
    private(set) var turnIndex = 0
    private(set) var turnStartedAt = Date()

    /// Called once when the last turn ends (timer, "Finish session", or AI's closing).
    var onFinished: (() -> Void)?

    private var aiTurnTask: Task<Void, Never>?

    var turn: SessionTurn { turns[turnIndex] }
    var isAITurn: Bool { turn.floor != userSide }
    var isAISpeaking: Bool { conversation?.isModelSpeaking ?? false }
    var isUserSpeaking: Bool { conversation?.isUserSpeaking ?? false }

    /// Spoken lines only (moderator notes are system messages and stay hidden).
    var transcript: [Line] {
        (conversation?.messages ?? []).compactMap { message in
            guard message.role != .system else { return nil }
            let text = message.content.compactMap { part -> String? in
                switch part {
                case .audio(let audio), .inputAudio(let audio): return audio.transcript
                case .text(let text), .inputText(let text): return text
                }
            }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Line(id: message.id, isAI: message.role == .assistant, text: text)
        }
    }

    // Starts a live debate: fetch a key, connect, then configure the AI's
    // persona, voice, topic, and which side it argues.
    func start(persona: Persona, topic: DebateTopic, aiSide: String) async {
        guard status == .idle else { return }
        status = .connecting
        let conversation = Conversation()
        self.conversation = conversation
        do {
            let key = try await RealtimeKeyService.fetchEphemeralKey()
            try await conversation.connect(ephemeralKey: key, model: Self.model)
            try await waitForSession(conversation)

            try conversation.updateSession { session in
                session.instructions = persona.debateInstructions(topic: topic, aiSide: aiSide)
                    + " This is a formal debate run by a moderator. Follow the moderator's"
                    + " system notes about whose turn it is, and never speak during the user's speeches."
                session.audio.output.voice = .init(rawValue: persona.voice) ?? .sage
                // Transcribe the user too, so their lines show up in the transcript.
                session.audio.input.transcription = .init(model: .gpt4oMini, language: "en")
            }
            status = .live
            turnIndex = 0
            turnStartedAt = Date()
            configureTurn()
        } catch {
            fail(error)
        }
    }

    /// Moves to the next turn, or finishes after the last one. Safe to call from the
    /// timer, the "I'm done" button, and the AI-finished watcher; `index` guards
    /// against a double advance.
    func advance(from index: Int) {
        guard status == .live, index == turnIndex else { return }
        aiTurnTask?.cancel()
        interruptAI()
        if turnIndex + 1 < turns.count {
            turnIndex += 1
            turnStartedAt = Date()
            configureTurn()
        } else {
            finish()
        }
    }

    func finish() {
        guard status == .live || status == .connecting else { return }
        status = .finished
        stop()
        onFinished?()
    }

    func stop() {
        aiTurnTask?.cancel()
        aiTurnTask = nil
        conversation?.muted = true
        conversation = nil   // releasing it closes the WebRTC connection
    }

    // MARK: - Turn handling

    private func configureTurn() {
        guard let conversation else { return }
        let turn = turn
        let isCrossEx = turn.title.hasPrefix("Cross-Examination")
        let seconds = Int(turn.duration)

        do {
            // Auto-replies only during cross-ex. Elsewhere the user's audio still goes
            // into the conversation (so the AI can rebut it), but nothing triggers a reply.
            try conversation.updateSession { session in
                session.audio.input.turnDetection = .serverVad(
                    createResponse: isCrossEx,
                    interruptResponse: isCrossEx
                )
            }

            switch (isAITurn, isCrossEx) {
            case (true, true):
                try moderator("""
                    Cross-examination: you now question the user about their case for \(seconds) seconds. \
                    Ask one short, pointed question, then stop and wait for their answer. \
                    After each answer, ask a sharper follow-up. Don't make speeches.
                    """, respond: true)
            case (false, true):
                try moderator("""
                    Cross-examination: the user now questions you for \(seconds) seconds. \
                    Answer each question directly in one to three sentences. Don't ask questions back.
                    """, respond: false)
            case (true, false):
                let target = min(max(seconds / 2, 45), 120)
                try moderator("""
                    It is now your \(turn.title). Deliver it now as one continuous speech of about \
                    \(target) seconds. \(turn.floorTip) Respond to the specific arguments the user made. \
                    End with a clear one-sentence conclusion.
                    """, respond: true)
                watchAITurn(index: turnIndex)
            case (false, false):
                try moderator("""
                    It is now the user's \(turn.title). Listen silently and take note of their \
                    arguments. Do not respond until the moderator gives you the floor.
                    """, respond: false)
            }
        } catch {
            fail(error)
        }
    }

    /// Adds a hidden moderator note to the conversation, optionally asking for a reply.
    private func moderator(_ text: String, respond: Bool) throws {
        guard let conversation else { return }
        let item = Item.message(Item.Message(id: Self.itemID(), role: .system, content: [.inputText(text)]))
        try conversation.send(event: .createConversationItem(item))
        if respond { try conversation.send(event: .createResponse()) }
    }

    /// During an AI speech: once the AI has spoken and then gone quiet for a couple of
    /// seconds, its speech is over and the next turn starts. If it never starts
    /// talking, the user can still skip with the button.
    private func watchAITurn(index: Int) {
        aiTurnTask?.cancel()
        aiTurnTask = Task { [weak self] in
            var started = false
            for _ in 0..<200 {   // up to 20s for the reply to start
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                if self.isAISpeaking { started = true; break }
            }
            guard started else { return }

            var quiet: Duration = .zero
            while quiet < .seconds(2) {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                quiet = self.isAISpeaking ? .zero : quiet + .milliseconds(250)
            }
            self?.advance(from: index)
        }
    }

    /// Stops the AI mid-sentence (turn ended while it was still talking).
    private func interruptAI() {
        guard let conversation, conversation.isModelSpeaking else { return }
        try? conversation.send(event: .cancelResponse())
        try? conversation.send(event: .outputAudioBufferClear())
    }

    private func waitForSession(_ conversation: Conversation) async throws {
        for _ in 0..<100 {   // 10s
            if conversation.session != nil { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw URLError(.timedOut)
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = message
        status = .failed(message)
        stop()
    }

    private static func itemID() -> String {
        "mod_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(28)
    }
}
