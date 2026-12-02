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

    /// Interview only: the questions to ask, in order. The app picks every next step
    /// (see `nextInterviewNote`) so the AI works through these real interview questions
    /// instead of improvising its own or following up forever.
    let interviewQuestions: [String]
    private var nextQuestion = 1        // the first is asked in the opening
    private var followUps = 0           // follow-ups asked so far on the current question
    /// Follow-ups on one question before moving on, whatever the answers.
    private static let maxFollowUps = 2
    private var persona: Persona?
    /// The planned next line for the answer being replied to (see `InterviewFollowUpWriter`).
    private var pendingPlan: Task<InterviewFollowUpWriter.Plan?, Never>?
    private var interviewClosed = false
    private var replyTask: Task<Void, Never>?
    /// Where the interview was before the reply now playing, so a reply that gets cut
    /// off is asked again instead of skipped.
    private var stepBeforeReply: (nextQuestion: Int, followUps: Int, closed: Bool)?
    private var aiCutOff = false          // the user (or noise) cut the AI off
    private var canInterrupt = false      // the server lets the user talk over the AI
    private var speechStartMs = 0
    private var lastSpeechMs = 0          // how long the user's last stretch of speech was
    /// Wall-clock times, to tell the user's answer apart from the AI's own voice coming
    /// back through the mic (the server can't: to it, both are just "speech").
    private var speechStartedAt: Date?
    private var aiStoppedAt: Date?
    /// The user's transcribed lines by item ID, to check an answer has real words in it.
    private var userText: [String: String] = [:]
    /// Interview: speech counts as an answer only if this much of it came after the
    /// interviewer finished talking. Less is a cough, a click, or the tail of the
    /// interviewer's own voice.
    private static let minimumAnswerSeconds: TimeInterval = 1.5
    /// Interview: an answer needs at least this many words once transcribed.
    private static let minimumAnswerWords = 3
    /// Interview: after the user stops, wait this long before the interviewer speaks,
    /// so a short thinking pause doesn't get talked over.
    private static let replyPatience: Duration = .milliseconds(1500)
    /// With less than this left, the interviewer closes instead of asking more.
    private static let interviewClosingSeconds: TimeInterval = 40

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
        self.interviewQuestions = mode == .interview ? Self.pickInterviewQuestions() : []
    }

    /// "Tell me about yourself" first, then five others in a random order. "What
    /// questions do you have for me?" is left out: the AI shouldn't answer questions.
    private static func pickInterviewQuestions() -> [String] {
        let all = SessionStructure.interviewQuestions
        guard let opener = all.first else { return [] }
        let rest = all.dropFirst().filter { !$0.hasPrefix("What questions do you have") }
        return [opener] + rest.shuffled().prefix(5)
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
        self.persona = persona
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
                // The phone is on speaker at arm's length: filter room noise before the
                // server decides whether someone is talking.
                session.audio.input.noiseReduction = .farField
            }
            status = .live
            Task { try? await Task.sleep(for: .seconds(3)); RealtimeConnection.logAudioProcessingState() }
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
        replyTask?.cancel()
        replyTask = nil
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
            aiStoppedAt = Date()
            log.debug("AI stopped talking")
        case let .inputAudioBufferSpeechStarted(_, itemID, audioStartMs):
            log.debug("User started talking")
            isUserSpeaking = true
            speechStartMs = audioStartMs
            speechStartedAt = Date()
            if mode == .interview { userStartedTalkingInInterview() }
            // Placeholder so the line keeps its place; text arrives with the transcription.
            if !transcript.contains(where: { $0.id == itemID }) {
                transcript.append(Line(id: itemID, isAI: false, text: ""))
            }
        case let .inputAudioBufferSpeechStopped(_, _, audioEndMs):
            lastSpeechMs = audioEndMs - speechStartMs
            log.debug("User stopped talking after \(self.lastSpeechMs) ms")
            isUserSpeaking = false
        case let .inputAudioBufferCommitted(_, itemID, _):
            // The user's audio is now in the conversation, so a reply can hear it.
            if mode == .interview { userFinishedTalkingInInterview(itemID: itemID) }

        case let .conversationItemInputAudioTranscriptionFailed(_, _, _, error):
            log.error("Transcription failed: \(error.message, privacy: .public)")
        case let .conversationItemInputAudioTranscriptionCompleted(_, itemID, _, text, _, _):
            log.debug("User said: \(text, privacy: .private)")
            userText[itemID] = text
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
            //
            // When the AI opens with a question, that opening can't be talked over at first:
            // a click as the mic starts, a cough or room noise would otherwise cancel it
            // before a word plays, and then both sides wait for each other in silence.
            // Barge-in comes back once the opening has been said.
            let opensWithQuestion = role == .questioning
            try setTurnDetection(backAndForth: backAndForth, interruptible: backAndForth && !opensWithQuestion)

            switch role {
            case .questioning:
                try moderator(questioningNote(seconds: seconds), respond: true)
                allowInterruptionsAfterOpening(index: turnIndex)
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

    private func setTurnDetection(backAndForth: Bool, interruptible: Bool) throws {
        // In an interview the app chooses every reply (`interviewerReply`), so the
        // server never replies on its own there.
        let autoReply = backAndForth && mode != .interview
        // The interviewer is never cut off: its turns are a sentence or two, and on a
        // loudspeaker its own voice coming back through the mic kept cutting it off.
        let interruptible = interruptible && mode != .interview
        canInterrupt = interruptible
        try updateSession { session in
            session.audio.input.turnDetection = mode == .debate || !backAndForth
                ? .serverVad(createResponse: autoReply, interruptResponse: interruptible)
                : .semanticVad(createResponse: autoReply, eagerness: .low, interruptResponse: interruptible)
        }
    }

    /// Turns barge-in back on once the AI has said its opening question (or, if it never
    /// starts talking, after the wait gives up, so the user isn't stuck unable to interrupt).
    private func allowInterruptionsAfterOpening(index: Int) {
        aiTurnTask?.cancel()
        aiTurnTask = Task { [weak self] in
            let said = await self?.waitForAIPart() ?? false
            guard let self, !Task.isCancelled, self.status == .live, self.turnIndex == index else { return }
            if !said { self.log.debug("Opening question never started") }
            try? self.setTurnDetection(backAndForth: true, interruptible: true)
        }
    }

    // MARK: - Interview

    /// The user started talking. If that cuts off an interviewer reply (only possible
    /// when barge-in is on), the reply's step is rewound so it gets asked again.
    ///
    /// A pending reply is NOT called off here. The server often reports "speech started"
    /// in the same instant it commits the answer, with nobody talking (and an echo of the
    /// AI does the same); cancelling the reply on that left the interview waiting forever
    /// after the first answer. Semantic VAD with low eagerness already waits out pauses.
    private func userStartedTalkingInInterview() {
        guard canInterrupt, isAIResponding || isAISpeaking else { return }
        aiCutOff = true
        if let step = stepBeforeReply {
            (nextQuestion, followUps, interviewClosed) = step
            stepBeforeReply = nil
        }
    }

    /// A stretch of the user's audio was committed. It gets the next step of the
    /// interview only if it's a real answer:
    /// - enough of it came after the interviewer stopped talking (the server sometimes
    ///   opens a "speech" stretch before the interviewer replies, which then swallows the
    ///   interviewer's own voice from the speaker; that used to count as an answer, so the
    ///   next question came right away), and
    /// - once transcribed, it has a few real words and isn't the interviewer's question
    ///   coming back through the mic.
    private func userFinishedTalkingInInterview(itemID: String) {
        let now = Date()
        let speechStart = speechStartedAt ?? now
        let afterAI = isAISpeaking || isAIResponding
            ? 0 : now.timeIntervalSince(max(speechStart, aiStoppedAt ?? .distantPast))
        guard afterAI >= Self.minimumAnswerSeconds || aiCutOff else {
            log.debug("Ignored \(String(format: "%.1f", afterAI), privacy: .public) s of speech after the interviewer (echo or noise)")
            return
        }
        interviewerReply(after: itemID)
    }

    /// Tells the interviewer what to say next: once the answer checks out, the user has
    /// had a moment of quiet, and the interviewer has finished its current sentence.
    private func interviewerReply(after itemID: String) {
        guard status == .live, role == .questioning, !interviewClosed else { return }
        let cutOff = aiCutOff
        aiCutOff = false
        // Check the words first, in its own task: a burst of noise after a real answer
        // must not cancel the question already queued for that answer.
        Task { [weak self] in
            // The transcription lands shortly after the commit; give it up to 3 s.
            var text: String?
            for _ in 0..<30 {
                guard let self else { return }
                if let done = self.userText[itemID] { text = done; break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self else { return }
            if let text, !cutOff, !self.isRealAnswer(text) {
                self.log.debug("Ignored a non-answer: \(text, privacy: .private)")
                return
            }
            // Plan the next line while the patience pause runs, so it costs no extra time.
            self.scheduleReply(plan: text.flatMap { self.planNextLine(answer: $0) })
        }
    }

    /// Asks the text model what the interviewer should say to `answer`.
    private func planNextLine(answer: String) -> Task<InterviewFollowUpWriter.Plan?, Never>? {
        guard let persona else { return nil }
        let conversation = transcript.suffix(10).filter { !$0.text.isEmpty }
            .map { (isInterviewer: $0.isAI, text: $0.text) }
        let next = nextQuestion < interviewQuestions.count ? interviewQuestions[nextQuestion] : nil
        let followUps = followUps
        let log = log
        return Task {
            let started = Date()
            do {
                let plan = try await InterviewFollowUpWriter().plan(
                    persona: persona, conversation: conversation, answer: answer,
                    nextQuestion: next, followUpsSoFar: followUps, maxFollowUps: Self.maxFollowUps)
                log.debug("Planned \(plan.action.rawValue, privacy: .public) in \(String(format: "%.1f", Date().timeIntervalSince(started)), privacy: .public) s")
                return plan
            } catch {
                log.error("Couldn't plan the next line: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    /// The interview is waiting on the interviewer and the user can tap to move on
    /// (background noise can keep the server from ever deciding they've finished).
    var canAskNextQuestion: Bool {
        status == .live && mode == .interview && role == .questioning && !interviewClosed
            && !isAISpeaking && !isAIResponding
    }

    /// The user tapped "Next question": reply now, without waiting on the server.
    func askNextQuestion() {
        guard canAskNextQuestion else { return }
        scheduleReply(patience: false)
    }

    /// Queues the interviewer's next line (replacing any queued one): after a moment of
    /// quiet, once the interviewer has finished its current sentence.
    private func scheduleReply(patience: Bool = true,
                               plan: Task<InterviewFollowUpWriter.Plan?, Never>? = nil) {
        guard status == .live, role == .questioning, !interviewClosed else { return }
        let index = turnIndex
        let committedAt = Date()
        replyTask?.cancel()
        pendingPlan = plan
        replyTask = Task { [weak self] in
            guard let self else { return }
            guard patience else { return await self.sendReply(index: index) }

            // Patience: a short pause shouldn't be talked over. If the user starts again,
            // wait for them (their next commit replaces this task). Speech "started" in
            // the same instant as the commit is the server's phantom, not the user, so it
            // doesn't count; and nothing holds the interview up for more than 6 s.
            try? await Task.sleep(for: Self.replyPatience)
            for _ in 0..<60 {
                guard !Task.isCancelled else { return }
                let startedAgain = (self.speechStartedAt ?? .distantPast) > committedAt.addingTimeInterval(0.3)
                guard self.isUserSpeaking && startedAgain else { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            await self.sendReply(index: index)
        }
    }

    private func sendReply(index: Int) async {
            for _ in 0..<100 {   // 10s at most
                guard !Task.isCancelled else { return }
                if !self.isAIResponding && !self.isAISpeaking { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, self.status == .live, self.turnIndex == index,
                  !self.interviewClosed else { return }
            // Wait for the planned line (it's usually ready by now), but not forever.
            var plan: InterviewFollowUpWriter.Plan?
            if let pending = self.pendingPlan {
                plan = await withTaskGroup(of: InterviewFollowUpWriter.Plan?.self) { group in
                    group.addTask { await pending.value }
                    group.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
            }
            self.pendingPlan = nil
            guard !Task.isCancelled, self.status == .live, self.turnIndex == index,
                  !self.interviewClosed else { return }
            self.stepBeforeReply = (self.nextQuestion, self.followUps, self.interviewClosed)
            try? self.moderator(self.nextInterviewNote(plan: plan), respond: true)
    }

    /// At least a few words, and not mostly the interviewer's own last line (echo).
    private func isRealAnswer(_ text: String) -> Bool {
        let words = Self.words(text)
        guard words.count >= Self.minimumAnswerWords else { return false }
        guard let question = transcript.last(where: { $0.isAI && !$0.text.isEmpty })?.text else { return true }
        let asked = Set(Self.words(question))
        let echoed = words.filter { asked.contains($0) }.count
        return Double(echoed) / Double(words.count) < 0.7
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    /// One follow-up on each answer, then the next prepared question; once time is
    /// nearly up or the questions run out, a short close.
    private func nextInterviewNote(plan: InterviewFollowUpWriter.Plan? = nil) -> String {
        let remaining = turn.duration - Date().timeIntervalSince(turnStartedAt)
        let outOfQuestions = nextQuestion >= interviewQuestions.count
        let movingOn = plan.map { $0.action == .next } ?? (followUps > 0)
        if remaining < Self.interviewClosingSeconds || (outOfQuestions && movingOn) {
            interviewClosed = true
            log.debug("Interview closing")
            return """
                The interview is over. Thank the user warmly in one or two sentences and say \
                goodbye. Don't ask anything else and don't give feedback.
                """
        }
        // The planned line, written from the interview so far.
        if let plan {
            if plan.action == .followUp {
                followUps += 1
                log.debug("Interview follow-up \(self.followUps)")
            } else {
                followUps = 0
                nextQuestion += 1
                log.debug("Interview question \(self.nextQuestion) of \(self.interviewQuestions.count)")
            }
            return """
                Say this to the user now, in your own voice and keeping its meaning, then stop \
                and let them answer: "\(plan.line)"
                """
        }

        // No plan (no transcript, or the planner failed): one follow-up, then move on.
        if followUps == 0 {
            followUps = 1
            log.debug("Interview follow-up")
            return """
                Ask one short follow-up question about something specific the user just said, \
                for example asking for a concrete example, the result, or what they learned. \
                Don't move on to a new question yet.
                """
        }
        followUps = 0
        let question = interviewQuestions[nextQuestion]
        nextQuestion += 1
        log.debug("Interview question \(self.nextQuestion) of \(self.interviewQuestions.count)")
        return """
            Acknowledge the user's answer in a few words without judging it, then ask exactly \
            this next interview question, worded naturally: "\(question)"
            """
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
                short sentence, then ask exactly this first question, worded naturally: \
                "\(interviewQuestions.first ?? "Tell me about yourself.")" Then stop and let them answer.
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
