//
//  AIModel.swift
//  Sonora
//

//  Runs a live voice session against an AI persona over the OpenAI Realtime API:
//  a debate (the AI argues the other side), an interview (the AI interviews you), or
//  public speaking (the AI is your audience, then asks questions). The user is always
//  side "a", and the turns come from `SessionStructure.aiTurns(for:)`.
//
//  How the AI follows the format (see `AIRole`):
//  - User speeches: the AI hears everything but auto-replies are off, so it stays quiet.
//  - AI speeches: a hidden moderator note asks for the speech; the turn advances
//    by itself once the AI finishes talking.
//  - Questions (cross-ex, the interview, Q&A): auto-replies are on, so it's a natural
//    back and forth.
//
//  Talks to `RealtimeConnection` (our copy of the package's WebRTC connector) rather
//  than the package's `Conversation`: that class only records items from the old
//  `conversation.item.created` event, so against the current API its transcript stays
//  empty, and the package's connector drops the call on events it can't decode.
//

import AVFAudio
import Foundation
import OSLog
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

    /// What the AI does during a turn.
    enum AIRole {
        case listening     // the user speaks; the AI stays silent
        case speaking      // the AI gives a speech
        case questioning   // the AI asks, the user answers
        case answering     // the user asks, the AI answers
    }

    /// Change this one line to switch realtime models (must match RealtimeKeyService).
    static let model: Model = .gptRealtimeMini

    private var connector: RealtimeConnection?   // the live WebRTC link to OpenAI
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
    let mode: Session.Mode
    let turns: [SessionTurn]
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
    var role: AIRole { role(for: turnIndex) }

    init(mode: Session.Mode) {
        self.mode = mode
        self.turns = SessionStructure.aiTurns(for: mode)
    }

    func role(for index: Int) -> AIRole {
        let turn = turns[index]
        switch mode {
        case .debate:
            let isCrossEx = turn.title.hasPrefix("Cross-Examination")
            let aiHasFloor = turn.floor != userSide
            switch (isCrossEx, aiHasFloor) {
            case (true, true): return .questioning
            case (true, false): return .answering
            case (false, true): return .speaking
            case (false, false): return .listening
            }
        case .interview:
            return .questioning
        case .speech:
            return index == 0 ? .listening : .questioning
        }
    }

    // Starts a live session: fetch a key, connect, then configure the AI's
    // persona, voice, and (for debates) topic and side.
    func start(persona: Persona, topic: DebateTopic?) async {
        guard status == .idle else { return }
        status = .connecting
        do {
            guard await AVAudioApplication.requestRecordPermission() else {
                throw RealtimeConnection.ConnectionError.missingAudioPermission
            }
            let key = try await RealtimeKeyService.fetchEphemeralKey()
            var request = URLRequest(url: URL(string: "https://api.openai.com/v1/realtime/calls")!
                .appending(queryItems: [URLQueryItem(name: "model", value: Self.model.rawValue)]))
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

            let connector = try await RealtimeConnection.connect(using: request)
            self.connector = connector
            listen(to: connector)
            try await waitForSession()

            try updateSession { session in
                session.instructions = persona.sessionInstructions(mode: mode, topic: topic)
                    + "\n\nThis session is run by a moderator. Follow the moderator's system notes"
                    + " about whose turn it is, and never speak while the user is giving a speech."
                    + (mode == .debate
                        ? " The forty five second limit applies to cross-examination only: when the moderator"
                            + " gives you a speech, speak for the full length it asks for, and when it asks you to"
                            + " continue, carry on the same speech without restarting it."
                        : "")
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
        try connector?.send(event)
    }

    // MARK: - Server events

    private func listen(to connector: RealtimeConnection) {
        eventsTask = Task { [weak self] in
            for await event in connector.events {
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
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
                downFor = connector.state == .disconnected ? downFor + 1 : 0
                if downFor >= 4 {
                    self.fail(URLError(.networkConnectionLost))
                    return
                }
            }
        }
    }

    private var log: Logger { RealtimeConnection.log }

    private func handle(_ event: ServerEvent) {
        switch event {
        case let .sessionCreated(_, session), let .sessionUpdated(_, session):
            self.session = session
        case let .error(_, error):
            log.error("Server error: \(error.message, privacy: .public)")
        case .responseCreated:
            isAIResponding = true
        case let .responseDone(_, response):
            isAIResponding = false
            log.debug("AI reply \(String(describing: response.status), privacy: .public)")
        case .outputAudioBufferStarted:
            isAISpeaking = true
            log.debug("AI started talking")
        case .outputAudioBufferStopped:
            isAISpeaking = false
            log.debug("AI stopped talking")
        case let .inputAudioBufferSpeechStarted(_, itemID, _):
            log.debug("User started talking")
            isUserSpeaking = true
            // Placeholder so the line keeps its place; text arrives with the transcription.
            if !transcript.contains(where: { $0.id == itemID }) {
                transcript.append(Line(id: itemID, isAI: false, text: ""))
            }
        case .inputAudioBufferSpeechStopped:
            isUserSpeaking = false
        case let .conversationItemInputAudioTranscriptionCompleted(_, itemID, _, text, _, _):
            log.debug("User said: \(text, privacy: .private)")
            setLine(id: itemID, isAI: false) { _ in text }
        case let .responseAudioTranscriptDelta(_, _, itemID, _, _, delta):
            setLine(id: itemID, isAI: true) { $0 + delta }
        case let .responseAudioTranscriptDone(_, _, itemID, _, _, text):
            log.debug("AI said: \(text, privacy: .private)")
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
        let role = role
        log.debug("Turn \(self.turnIndex + 1) of \(self.turns.count): \(turn.title, privacy: .public), AI \(String(describing: role), privacy: .public)")
        let seconds = Int(turn.duration)
        let backAndForth = role == .questioning || role == .answering

        do {
            // Auto-replies only in a back and forth. Elsewhere the user's audio still goes
            // into the conversation (so the AI can respond to it later), but nothing
            // triggers a reply. Outside debates, semantic VAD with low eagerness waits out
            // the user's thinking pauses instead of jumping in mid-answer.
            try updateSession { session in
                session.audio.input.turnDetection = mode == .debate || !backAndForth
                    ? .serverVad(createResponse: backAndForth, interruptResponse: backAndForth)
                    : .semanticVad(createResponse: true, eagerness: .low, interruptResponse: true)
            }

            switch role {
            case .questioning:
                try moderator(questioningNote(seconds: seconds), respond: true)
            case .answering:
                try moderator("""
                    Cross-examination: the user now questions you for \(seconds) seconds. \
                    Answer each question directly in one to three sentences. Don't ask questions back.
                    """, respond: false)
            case .speaking:
                // One realtime reply rarely runs past a minute, so a full speech is given in
                // parts: this opens it, and `watchAITurn` asks for the next part each time the
                // AI goes quiet with time still on the clock.
                try moderator("""
                    It is now your \(turn.title), a formal speech of about \(seconds / 60) minutes that you \
                    will give in several parts. \(turn.floorTip) In this first part, speak continuously for \
                    about a minute: open with your position, then make your first point with a reason and a \
                    concrete example, and answer a specific argument the user made. Don't conclude yet; \
                    you'll be asked to continue. Start directly with your argument.
                    """, respond: true)
                watchAITurn(index: turnIndex)
            case .listening:
                try moderator("""
                    It is now the user's \(turn.title). Listen silently and take note of what they say. \
                    Do not respond until the moderator gives you the floor.
                    """, respond: false)
            }
        } catch {
            fail(error)
        }
    }

    /// The note that opens a turn where the AI asks the questions.
    private func questioningNote(seconds: Int) -> String {
        switch mode {
        case .debate:
            return """
                Cross-examination: you now question the user about their case for \(seconds) seconds. \
                Ask one short, pointed question, then stop and wait for their answer. \
                After each answer, ask a sharper follow-up. Don't make speeches.
                """
        case .interview:
            return """
                The interview starts now and lasts about \(seconds / 60) minutes. Greet the user in one \
                short sentence, then ask your first question and stop to let them answer.
                """
        case .speech:
            return """
                The user has finished their speech, and you now have about \(seconds / 60) minutes of \
                audience questions. React to the speech in one short sentence, then ask one question \
                about something specific they said, and stop to let them answer.
                """
        }
    }

    /// Adds a hidden moderator note to the conversation, optionally asking for a reply.
    private func moderator(_ text: String, respond: Bool) throws {
        let item = Item.message(Item.Message(id: Self.itemID(), role: .system, content: [.inputText(text)]))
        try send(.createConversationItem(item))
        if respond { try send(.createResponse()) }
    }

    /// Below this much time left in an AI speech, it gets its closing part instead of
    /// another point.
    private static let wrapUpSeconds: TimeInterval = 75
    /// Below this, there's no room for another part: the turn ends when the AI goes quiet.
    private static let minimumPartSeconds: TimeInterval = 25

    /// During an AI speech: each time the AI has spoken and then gone quiet for a couple
    /// of seconds, it's asked for the next part of its speech while there's time left,
    /// then for a closing part. After the closing part, the next turn starts. If it
    /// never starts talking, the user can still skip with the button.
    private func watchAITurn(index: Int) {
        aiTurnTask?.cancel()
        aiTurnTask = Task { [weak self] in
            var concluded = false
            for _ in 0..<12 {   // plenty for any speech; guards against a runaway loop
                guard let finished = await self?.waitForAIPart(), finished else { return }
                guard let self, !Task.isCancelled, self.status == .live, self.turnIndex == index else { return }

                let remaining = self.turn.duration - Date().timeIntervalSince(self.turnStartedAt)
                if concluded || remaining < Self.minimumPartSeconds { break }

                if remaining < Self.wrapUpSeconds {
                    concluded = true
                    try? self.moderator("""
                        You have about \(Int(remaining) - 10) seconds left in your \(self.turn.title). \
                        Close it now: sum up why your side wins in a few sentences and end with \
                        a clear one-sentence conclusion.
                        """, respond: true)
                } else {
                    try? self.moderator("""
                        Continue your \(self.turn.title); about \(Int(remaining)) seconds remain. \
                        Speak continuously for about a minute \
                        on your next point, one you haven't made yet, with a reason and a concrete example, \
                        and answer another specific argument the user made. Don't repeat earlier points, \
                        don't greet or recap, and don't conclude yet. Pick up right where you left off.
                        """, respond: true)
                }
            }
            self?.advance(from: index)
        }
    }

    /// Waits for the AI to start a reply and then go quiet for two seconds.
    /// False if it never started talking (within 20s) or the task was cancelled.
    private func waitForAIPart() async -> Bool {
        var started = false
        for _ in 0..<200 {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return false }
            if isAISpeaking { started = true; break }
        }
        guard started else { return false }

        var quiet: Duration = .zero
        while quiet < .seconds(2) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return false }
            quiet = (isAISpeaking || isAIResponding) ? .zero : quiet + .milliseconds(250)
        }
        return true
    }

    /// Stops the AI mid-sentence (turn ended while it was still talking).
    private func interruptAI() {
        // Also while a reply is still generating, or it would start talking over the next turn.
        guard isAISpeaking || isAIResponding else { return }
        if isAIResponding { try? send(.cancelResponse()) }
        if isAISpeaking { try? send(.outputAudioBufferClear()) }
        isAISpeaking = false
        isAIResponding = false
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
        log.error("Session failed: \(message, privacy: .public)")
        errorMessage = message
        status = .failed(message)
        stop()
    }

    private static func itemID() -> String {
        "mod_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(28)
    }
}
