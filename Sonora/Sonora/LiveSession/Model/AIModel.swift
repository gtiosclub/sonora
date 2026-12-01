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
//  Talks to `WebRTCConnector` directly rather than the package's `Conversation`:
//  that class only records items from the old `conversation.item.created` event,
//  so against the current API its transcript stays empty.
//

import AVFAudio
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

    private var connector: WebRTCConnector?      // the live WebRTC link to OpenAI
    private var session: Core.Session?           // latest config from the server
    private var eventsTask: Task<Void, Never>?
    private var connectionTask: Task<Void, Never>?
    var errorMessage: String?                    // surfaces any failure to the UI

    private(set) var isAISpeaking = false
    private var isAIResponding = false   // a reply is still generating (audio can lag or gap)
    private(set) var isUserSpeaking = false
    private(set) var isMuted = false
    /// Spoken lines in order (moderator notes are never added).
    private(set) var transcript: [Line] = []

    private(set) var status: Status = .idle
    let turns = SessionStructure.turns(for: .debate)
    let userSide: SessionSide = .a
    private(set) var turnIndex = 0
    private(set) var turnStartedAt = Date()

    /// Called once when the last turn ends (timer, "Finish session", or AI's closing).
    var onFinished: (() -> Void)?

    private var aiTurnTask: Task<Void, Never>?

    /// The spoken transcript as plain data, for saving on the session document.
    var transcriptRecords: [[String: String]] {
        transcript.filter { !$0.text.isEmpty }.map { ["speaker": $0.isAI ? "ai" : "user", "text": $0.text] }
    }

    var turn: SessionTurn { turns[turnIndex] }
    var isAITurn: Bool { turn.floor != userSide }

    // Starts a live debate: fetch a key, connect, then configure the AI's
    // persona, voice, topic, and which side it argues.
    func start(persona: Persona, topic: DebateTopic, aiSide: String) async {
        guard status == .idle else { return }
        status = .connecting
        do {
            guard await AVAudioApplication.requestRecordPermission() else {
                throw WebRTCConnector.WebRTCError.missingAudioPermission
            }
            let key = try await RealtimeKeyService.fetchEphemeralKey()
            var request = URLRequest(url: URL(string: "https://api.openai.com/v1/realtime/calls")!
                .appending(queryItems: [URLQueryItem(name: "model", value: Self.model.rawValue)]))
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

            let connector = try await WebRTCConnector.create(connectingTo: request)
            self.connector = connector
            listen(to: connector)
            try await waitForSession()

            try updateSession { session in
                session.instructions = persona.debateInstructions(topic: topic, aiSide: aiSide)
                    + " This is a formal debate run by a moderator. Follow the moderator's"
                    + " system notes about whose turn it is, and never speak during the user's speeches."
                    + " The forty five second limit applies to cross-examination only: when the moderator"
                    + " gives you a speech, speak for the full length it asks for."
                    + " Never thank, address, or mention the moderator; speak only to the user."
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
        eventsTask?.cancel()
        eventsTask = nil
        connectionTask?.cancel()
        connectionTask = nil
        connector?.disconnect()
        connector = nil
        isAISpeaking = false
        isAIResponding = false
        isUserSpeaking = false
    }

    func toggleMute() {
        guard let connector else { return }
        connector.toggleMute()
        isMuted = connector.isMuted
    }

    func send(_ event: ClientEvent) throws {
        try connector?.send(event: event)
    }

    // MARK: - Server events

    private func listen(to connector: WebRTCConnector) {
        eventsTask = Task { [weak self] in
            do {
                for try await event in connector.events {
                    guard let self, !Task.isCancelled else { return }
                    self.handle(event)
                }
            } catch {
                self?.fail(error)
                return
            }
            // The stream only ends on its own if the connection went away.
            guard let self, !Task.isCancelled, self.status == .live else { return }
            self.fail(URLError(.networkConnectionLost))
        }

        // The event stream stays open when the network drops, so also watch the
        // data channel: gone for a few seconds mid-debate means the call is lost.
        connectionTask = Task { [weak self] in
            var downFor = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                guard self.status == .live else { continue }
                downFor = connector.status == .disconnected ? downFor + 1 : 0
                if downFor >= 4 {
                    self.fail(URLError(.networkConnectionLost))
                    return
                }
            }
        }
    }

    private func handle(_ event: ServerEvent) {
        switch event {
        case let .sessionCreated(_, session), let .sessionUpdated(_, session):
            self.session = session
        case let .error(_, error):
            print("Realtime error:", error)
        case .responseCreated:
            isAIResponding = true
        case .responseDone:
            isAIResponding = false
        case .outputAudioBufferStarted:
            isAISpeaking = true
        case .outputAudioBufferStopped:
            isAISpeaking = false
        case let .inputAudioBufferSpeechStarted(_, itemID, _):
            isUserSpeaking = true
            // Placeholder so the line keeps its place; text arrives with the transcription.
            if !transcript.contains(where: { $0.id == itemID }) {
                transcript.append(Line(id: itemID, isAI: false, text: ""))
            }
        case .inputAudioBufferSpeechStopped:
            isUserSpeaking = false
        case let .conversationItemInputAudioTranscriptionCompleted(_, itemID, _, text, _, _):
            setLine(id: itemID, isAI: false) { _ in text }
        case let .responseAudioTranscriptDelta(_, _, itemID, _, _, delta):
            setLine(id: itemID, isAI: true) { $0 + delta }
        case let .responseAudioTranscriptDone(_, _, itemID, _, _, text):
            setLine(id: itemID, isAI: true) { _ in text }
        default:
            break
        }
    }

    private func setLine(id: String, isAI: Bool, _ update: (String) -> String) {
        if let index = transcript.firstIndex(where: { $0.id == id }) {
            let line = transcript[index]
            transcript[index] = Line(id: id, isAI: line.isAI, text: update(line.text))
        } else {
            transcript.append(Line(id: id, isAI: isAI, text: update("")))
        }
    }

    private func updateSession(_ change: (inout Core.Session) -> Void) throws {
        guard var session else { throw URLError(.cannotConnectToHost) }
        change(&session)
        self.session = session
        session.id = nil   // the update endpoint rejects the id
        try send(.updateSession(session))
    }

    // MARK: - Turn handling

    private func configureTurn() {
        let turn = turn
        let isCrossEx = turn.title.hasPrefix("Cross-Examination")
        let seconds = Int(turn.duration)

        do {
            // Auto-replies only during cross-ex. Elsewhere the user's audio still goes
            // into the conversation (so the AI can rebut it), but nothing triggers a reply.
            try updateSession { session in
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
                let target = min(max(seconds / 2, 60), 120)
                try moderator("""
                    It is now your \(turn.title). This is a formal speech, not a quick reply: speak \
                    continuously for about \(target) seconds. \(turn.floorTip) Make two or three distinct \
                    points, each with a reason and a concrete example, and answer the specific arguments \
                    the user made. End with a clear one-sentence conclusion. Start directly with your argument.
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
        let item = Item.message(Item.Message(id: Self.itemID(), role: .system, content: [.inputText(text)]))
        try send(.createConversationItem(item))
        if respond { try send(.createResponse()) }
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
                let busy = self.isAISpeaking || self.isAIResponding
                quiet = busy ? .zero : quiet + .milliseconds(250)
            }
            self?.advance(from: index)
        }
    }

    /// Stops the AI mid-sentence (turn ended while it was still talking).
    private func interruptAI() {
        guard isAISpeaking else { return }
        try? send(.cancelResponse())
        try? send(.outputAudioBufferClear())
    }

    private func waitForSession() async throws {
        for _ in 0..<100 {   // 10s
            if session != nil { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw URLError(.timedOut)
    }

    private func fail(_ error: Error) {
        guard status == .live || status == .connecting else { return }
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = message
        status = .failed(message)
        stop()
    }

    private static func itemID() -> String {
        "mod_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(28)
    }
}
