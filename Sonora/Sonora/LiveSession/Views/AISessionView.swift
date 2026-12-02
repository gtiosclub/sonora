//
//  AISessionView.swift
//  Sonora
//

//  A session against an AI persona: a debate (it argues the other side), an
//  interview (it interviews you), or public speaking (it's your audience, then asks
//  questions). Pick a persona, then talk to it by voice through the rounds in
//  `SessionStructure.aiTurns(for:)`. Your side is recorded and analyzed like any
//  other session when it ends. Layout follows the "AI Live Session" Figma frames.
//
//  The debate runs turn by turn (`TurnBasedDebateModel`); the interview and audience
//  modes are a live Realtime call (`AIOpponentViewModel`). Both drive this screen
//  through `AISessionDriver`.
//

import SwiftUI
import FirebaseFirestore

private enum AISessionColor {
    static let background = Color(hex: 0xF2F1EC)
    static let stage = Color(hex: 0xF5F6F5)
    static let timer = Color(hex: 0x8A9A4B)
    static let mic = Color(hex: 0x8A9A4B)
    static let camera = Color(hex: 0xD9D9D9)
    static let endCall = Color(hex: 0xE8622F)
    static let prompt = Color(hex: 0xBEBBDB)
    static let border = Color(hex: 0xBDB9E0)
}

struct AISessionView: View {
    let session: Session
    /// Called after the feedback is reviewed, to close the whole flow back to Home.
    /// Without it the screen just pops itself.
    var onExit: (() -> Void)? = nil

    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var model: any AISessionDriver
    @State private var recorder: AISessionRecorder
    @State private var persona: Persona
    @State private var hasStarted = false
    @State private var isEnding = false
    @State private var showAnalysis = false
    @State private var startedAt: Date?
    @State private var cameraOff = false
    @State private var confirmLeave = false
    @State private var notice: String?
    @State private var leaveAfterNotice = false

    /// Shorter than this and there's nothing worth analyzing, same rule as live sessions.
    private static let minimumSeconds: TimeInterval = 30

    private var userID: String { auth.userID ?? "" }

    private var hasEnoughToSave: Bool {
        guard let startedAt else { return false }
        return Date().timeIntervalSince(startedAt) >= Self.minimumSeconds
    }

    init(session: Session, onExit: (() -> Void)? = nil) {
        self.session = session
        self.onExit = onExit
        let recorder = AISessionRecorder()
        _recorder = State(initialValue: recorder)
        _model = State(initialValue: session.mode == .debate
            ? TurnBasedDebateModel(recorder: recorder)
            : AIOpponentViewModel(mode: session.mode))
        _persona = State(initialValue: Persona.aiPartners(for: session.mode)[0])
    }

    /// The debate has no live call: the user's turns are recorded and the AI replies in turn.
    private var isTurnBased: Bool { session.mode == .debate }

    private var topic: DebateTopic {
        DebateTopic.allCases.first { $0.question == session.prompt } ?? .aiInEducation
    }

    /// What each mode calls things on screen.
    private var copy: ModeCopy { ModeCopy(mode: session.mode, topic: topic) }

    var body: some View {
        AppLayout(backgroundColor: AISessionColor.background) {
            if isEnding {
                VStack {
                    Spacer()
                    ProgressView("Saving session...")
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hasStarted {
                liveView
            } else {
                lobby
            }
        }
        .navigationTitle(hasStarted ? "" : copy.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if !hasStarted && !isEnding {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { Task { await leave() } }
                }
            }
        }
        .confirmationDialog("End the \(copy.sessionNoun) now?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("End and get feedback") { Task { await wrapUp() } }
            Button("Leave without saving", role: .destructive) { Task { await leave() } }
            Button(copy.keepGoingButton, role: .cancel) {}
        }
        .alert(copy.navigationTitle, isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } }
        )) {
            if case .failed = model.status, hasEnoughToSave {
                Button("Get feedback so far") { notice = nil; Task { await wrapUp() } }
                Button("Leave without saving", role: .destructive) { notice = nil; Task { await leave() } }
            } else {
                Button("OK", role: .cancel) {
                    notice = nil
                    if case .failed = model.status { leaveAfterNotice = true }
                    if leaveAfterNotice { Task { await leave() } }
                }
            }
        } message: {
            Text(notice ?? "")
        }
        .fullScreenCover(isPresented: $showAnalysis) {
            NavigationStack {
                LiveSessionAnalysisView(session: session, userID: userID) {
                    showAnalysis = false
                }
            }
        }
        // However the analysis closes (the feedback screen's back chevron, or Close on a
        // loading/error screen), leave the finished AI session instead of landing back on it.
        .onChange(of: showAnalysis) { _, isPresenting in
            if !isPresenting {
                if let onExit { onExit() } else { dismiss() }
            }
        }
        .onChange(of: model.status) { _, status in
            if case .failed(let message) = status {
                notice = hasStarted && model.turnIndex > 0
                    ? "Lost the connection to \(persona.name). \(message)"
                    : "Couldn't connect to your AI partner. \(message)"
            }
        }
        // Silence the recording while the AI talks (with a short tail for the
        // speaker's echo) and while you're muted.
        .onChange(of: model.isAISpeaking) { _, speaking in
            if speaking {
                recorder.silenced = true
            } else {
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if !model.isAISpeaking { recorder.silenced = model.isMuted }
                }
            }
        }
        .onChange(of: model.isMuted) { _, muted in
            recorder.silenced = muted || model.isAISpeaking
        }
        // Turn timer: when it runs out, move on.
        .task(id: "\(model.turnIndex)-\(model.turnStartedAt.timeIntervalSince1970)") {
            guard model.status == .live else { return }
            let index = model.turnIndex
            let remaining = model.turn.duration - Date().timeIntervalSince(model.turnStartedAt)
            try? await Task.sleep(for: .seconds(max(0, remaining)))
            guard !Task.isCancelled else { return }
            model.advance(from: index)
        }
        .onDisappear {
            model.stop()
            recorder.shutDown()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - Lobby

    /// Laid out like the Figma "Drill detail" screen.
    private var lobby: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(copy.kicker)
                            .font(.caption.weight(.semibold))
                            .tracking(0.6)
                            .foregroundStyle(HomeColor.inactive)
                        Text(copy.headline)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(HomeColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            chip("\(totalMinutes) min")
                            chip(model.turns.count == 1 ? "1 round" : "\(model.turns.count) rounds")
                            chip(copy.roleChip)
                        }
                    }

                    sectionTitle("Choose your \(copy.partnerNoun)")
                    VStack(spacing: 10) {
                        ForEach(Persona.aiPartners(for: session.mode)) { option in
                            personaCard(option)
                        }
                    }

                    sectionTitle("How it works")
                    VStack(alignment: .leading, spacing: 14) {
                        step(1, "Pick your \(copy.partnerNoun)", copy.pickStep)
                        step(2, copy.talkStepTitle, copy.talkStep)
                        step(3, "Review your feedback",
                             "See how clear and confident you sounded, plus your filler words and pace.")
                    }

                    headphonesTip
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)

            Button {
                Task { await start() }
            } label: {
                Text(copy.startButton)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(HomeColor.orange, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(HomeColor.text)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .overlay(Capsule().stroke(AISessionColor.border, lineWidth: 1))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(HomeColor.text)
            .padding(.top, 4)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HomeColor.text)
                .frame(width: 30, height: 30)
                .background(HomeColor.yellow, in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HomeColor.text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(HomeColor.text.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var headphonesTip: some View {
        HStack(spacing: 14) {
            Image("TuxleyNotes")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 68)
            VStack(alignment: .leading, spacing: 4) {
                Label("Wear headphones", systemImage: "headphones")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HomeColor.text)
                Text("Tuxley's voice stays out of your recording, so your feedback is only about you.")
                    .font(.footnote)
                    .foregroundStyle(HomeColor.text.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(AISessionColor.border, lineWidth: 1))
    }

    private func personaCard(_ option: Persona) -> some View {
        let selected = option.id == persona.id
        return Button { persona = option } label: {
            HStack(spacing: 12) {
                Text(option.name.replacingOccurrences(of: "The ", with: "").prefix(1))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(HomeColor.purple, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                    Text(option.summary)
                        .font(.footnote)
                        .foregroundStyle(HomeColor.text.opacity(0.75))
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? HomeColor.purple : AISessionColor.border)
            }
            .padding(12)
            .background(selected ? AISessionColor.prompt.opacity(0.35) : Color.white,
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(selected ? HomeColor.purple : AISessionColor.border, lineWidth: selected ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live

    private var liveView: some View {
        VStack(spacing: 16) {
            if model.status == .connecting {
                Spacer()
                ProgressView(isTurnBased ? "Getting \(persona.name) ready..." : "Connecting to \(persona.name)...")
                Spacer()
            } else {
                timerPill
                roundCaption
                stage
                promptCard
                Spacer(minLength: 0)
                controls
                turnButton
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var timerPill: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, model.turn.duration - context.date.timeIntervalSince(model.turnStartedAt))
            Label(format(remaining), systemImage: "clock")
                .font(.system(size: 17, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(remaining <= 30 ? AISessionColor.endCall : AISessionColor.timer, in: Capsule())
        }
    }

    private var roundCaption: some View {
        Text("Round \(model.turnIndex + 1) of \(model.turns.count) · \(model.turn.title)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    /// Tuxley large, your own camera as a small overlay.
    private var stage: some View {
        ZStack(alignment: .bottomTrailing) {
            tuxley
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(height: 190)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
            .frame(height: 290)
            .background(AISessionColor.stage)
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(AISessionColor.border, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 24))

            selfView
                .frame(width: 110, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(AISessionColor.border, lineWidth: 1.5))
                .padding(12)
        }
    }

    @ViewBuilder
    private var selfView: some View {
        if recorder.hasCamera && !cameraOff {
            CameraPreview(session: recorder.session)
        } else {
            Image(systemName: cameraOff ? "video.slash" : "photo")
                .font(.title2)
                .foregroundStyle(HomeColor.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AISessionColor.stage)
        }
    }

    /// Mouth open while talking, closed otherwise (Figma "Mic check" poses).
    private var tuxley: Image {
        Image(model.isAISpeaking ? "TuxleyMicOpen" : "TuxleyMicClosed")
    }

    private var promptCard: some View {
        let turn = model.turn
        let mine = !model.isAITurn
        return VStack(alignment: .leading, spacing: 6) {
            Text("Prompt")
                .font(.system(size: 18, weight: .bold))
            Text(copy.prompt)
                .font(.system(size: 16))
            Divider().overlay(HomeColor.text.opacity(0.2)).padding(.vertical, 2)
            Text(mine ? "Your turn" : "\(persona.name)'s turn")
                .font(.subheadline.weight(.semibold))
            Text("You: \(mine ? turn.floorLabel : turn.otherLabel). \(mine ? turn.floorTip : turn.otherTip)")
                .font(.subheadline)
            if let phase = model.phaseText {
                Text(phase)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HomeColor.purple)
                    .padding(.top, 2)
            }
        }
        .foregroundStyle(HomeColor.text)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AISessionColor.prompt, in: RoundedRectangle(cornerRadius: 20))
    }

    private var controls: some View {
        HStack(spacing: 28) {
            circleButton(model.isMuted ? "mic.slash.fill" : "mic.fill",
                         fill: model.isMuted ? AISessionColor.camera : AISessionColor.mic,
                         tint: model.isMuted ? HomeColor.text : .white,
                         label: model.isMuted ? "Unmute" : "Mute") {
                model.toggleMute()
            }
            circleButton(cameraOff ? "video.slash.fill" : "camera.fill",
                         fill: AISessionColor.camera,
                         tint: HomeColor.text,
                         label: cameraOff ? "Turn camera on" : "Turn camera off") {
                cameraOff.toggle()
                recorder.cameraOff = cameraOff
            }
            circleButton("phone.down.fill", fill: AISessionColor.endCall, tint: .white, label: "End session") {
                confirmLeave = true
            }
        }
    }

    private func circleButton(_ symbol: String, fill: Color, tint: Color, label: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 78, height: 78)
                .background(fill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var turnButton: some View {
        VStack(spacing: 2) {
            Button(model.turnButtonTitle(finishTitle: copy.finishButton)) { model.turnButtonTapped() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HomeColor.purple)
                .padding(.vertical, 4)
            if let secondary = model.secondaryButtonTitle {
                Button(secondary) { model.secondaryButtonTapped() }
                    .font(.footnote)
                    .foregroundStyle(HomeColor.text.opacity(0.7))
            }
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - Flow

    private func start() async {
        do {
            // The debate records the mic directly (and sets up audio for record + play);
            // realtime sessions take the voice from the call itself.
            if isTurnBased { try TurnBasedDebateModel.configureAudioSession() }
            try await recorder.prepare(source: isTurnBased ? .microphone : .webRTC)
        } catch {
            notice = error.localizedDescription
            return
        }
        hasStarted = true
        startedAt = Date()
        UIApplication.shared.isIdleTimerDisabled = true   // no auto-lock mid-debate
        model.onFinished = { Task { await wrapUp() } }

        // Save who the opponent was on the session.
        try? await Firestore.firestore().collection("Sessions").document(session.id).updateData([
            "aIOpponent": ["id": persona.id, "name": persona.name, "persona": persona.summary],
        ])

        if isTurnBased {
            // Starts paused: the model resumes it for each of the user's turns.
            recorder.startRecording(source: .microphone, paused: true)
            await model.start(persona: persona, topic: topic)
        } else {
            await model.start(persona: persona, topic: nil)
            // Record after WebRTC has set up the audio session, so the capture shares it.
            if model.status == .live { recorder.startRecording(source: .webRTC) }
        }
    }

    /// Ends the debate: save the recording, mark the session complete, show feedback.
    private func wrapUp() async {
        guard !isEnding else { return }
        guard hasEnoughToSave else {
            model.stop()
            recorder.shutDown()
            leaveAfterNotice = true
            notice = "Sessions need at least \(Int(Self.minimumSeconds)) seconds to be analyzed, so this \(copy.sessionNoun) wasn't saved."
            return
        }
        isEnding = true
        model.stop()
        let spoken = await model.savedTranscript()
        let file = await recorder.stopRecording()
        recorder.shutDown()

        guard let file else {
            isEnding = false
            leaveAfterNotice = true
            notice = "Nothing was recorded, so there's no feedback for this \(copy.sessionNoun)."
            return
        }

        let sessionID = session.id
        let mode = session.mode
        // Keep what was said by both sides with the session (the analysis only sees your clip).
        try? await Firestore.firestore().collection("Sessions").document(sessionID)
            .updateData(["aiDebateTranscript": spoken])
        try? await completeSession(sessionID: sessionID)
        let me = userID
        Task.detached {
            await RecordingFinisher.finish(files: RecordedFiles(local: file), sessionID: sessionID,
                                           myID: me, opponentID: nil, mode: mode)
        }
        showAnalysis = true
    }

    /// Leaves without saving anything; the session is marked deleted.
    private func leave() async {
        model.stop()
        recorder.shutDown()
        try? await Firestore.firestore().collection("Sessions").document(session.id)
            .updateData(["status": Session.Status.deleted.rawValue])
        dismiss()
    }

    private var totalMinutes: Int {
        Int((model.turns.reduce(0) { $0 + $1.duration } / 60).rounded())
    }
}

// MARK: - Per-mode text

private struct ModeCopy {
    let navigationTitle: String
    let kicker: String
    let headline: String
    let prompt: String
    let roleChip: String
    let partnerNoun: String
    let pickStep: String
    let talkStepTitle: String
    let talkStep: String
    let startButton: String
    let finishButton: String
    let sessionNoun: String
    let keepGoingButton: String

    init(mode: Session.Mode, topic: DebateTopic) {
        switch mode {
        case .debate:
            navigationTitle = "AI Debate"
            kicker = "DEBATE"
            headline = topic.question
            prompt = topic.question
            roleChip = "You argue yes"
            partnerNoun = "opponent"
            pickStep = "Each one argues differently. Tuxley takes the side against you."
            talkStepTitle = "Debate out loud"
            talkStep = "Timed speeches, cross-examinations, and rebuttals. Tap \"I'm done\" to move on early."
            startButton = "Start debate"
            finishButton = "Finish debate"
            sessionNoun = "debate"
            keepGoingButton = "Keep debating"
        case .interview:
            navigationTitle = "AI Interview"
            kicker = "INTERVIEW"
            headline = "Mock job interview"
            prompt = "Answer Tuxley's questions like it's the real interview. Use specific examples."
            roleChip = "You answer"
            partnerNoun = "interviewer"
            pickStep = "Each one interviews differently, from friendly to tough."
            talkStepTitle = "Answer out loud"
            talkStep = "Tuxley asks one question at a time and follows up on vague answers."
            startButton = "Start interview"
            finishButton = "Finish interview"
            sessionNoun = "interview"
            keepGoingButton = "Keep going"
        case .speech:
            navigationTitle = "AI Audience"
            kicker = "PUBLIC SPEAKING"
            headline = "Give a speech to Tuxley"
            prompt = "Speak on any topic you like. Tuxley listens, then asks you questions about it."
            roleChip = "You speak"
            partnerNoun = "audience"
            pickStep = "Each one asks different kinds of questions after your speech."
            talkStepTitle = "Give your speech"
            talkStep = "Tuxley listens quietly. Tap \"I'm done\" when you finish, then answer its questions."
            startButton = "Start speech"
            finishButton = "Finish session"
            sessionNoun = "session"
            keepGoingButton = "Keep going"
        }
    }
}
