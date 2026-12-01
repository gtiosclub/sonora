//
//  AIDebateSessionView.swift
//  Sonora
//

//  A debate against an AI persona. Pick an opponent, then debate it by voice
//  through the same rounds as a live debate. Your side is recorded and analyzed
//  like any other session when it ends. Layout follows the "AI Live Session"
//  Figma frames.
//

import SwiftUI
import FirebaseFirestore

private enum AIDebateColor {
    static let background = Color(hex: 0xF2F1EC)
    static let stage = Color(hex: 0xF5F6F5)
    static let timer = Color(hex: 0x8A9A4B)
    static let mic = Color(hex: 0x8A9A4B)
    static let camera = Color(hex: 0xD9D9D9)
    static let endCall = Color(hex: 0xE8622F)
    static let prompt = Color(hex: 0xBEBBDB)
    static let border = Color(hex: 0xBDB9E0)
    static let soundWave = Color(hex: 0xF2C46B)
}

struct AIDebateSessionView: View {
    let session: Session

    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var model = AIOpponentViewModel()
    @State private var recorder = AIDebateRecorder()
    @State private var persona: Persona = Persona.debateOpponents[0]
    @State private var hasStarted = false
    @State private var isEnding = false
    @State private var showAnalysis = false
    @State private var startedAt: Date?
    @State private var cameraOff = false
    @State private var confirmLeave = false
    @State private var notice: String?

    /// Shorter than this and there's nothing worth analyzing, same rule as live sessions.
    private static let minimumSeconds: TimeInterval = 30

    private var userID: String { auth.userID ?? "" }

    private var topic: DebateTopic {
        DebateTopic.allCases.first { $0.question == session.prompt } ?? .aiInEducation
    }

    var body: some View {
        AppLayout(backgroundColor: AIDebateColor.background) {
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
        .navigationTitle(hasStarted ? "" : "AI Debate")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if !hasStarted && !isEnding {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { Task { await leave() } }
                }
            }
        }
        .confirmationDialog("End the debate now?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("End and get feedback") { Task { await wrapUp() } }
            Button("Leave without saving", role: .destructive) { Task { await leave() } }
            Button("Keep debating", role: .cancel) {}
        }
        .alert("AI debate", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } }
        )) {
            Button("OK", role: .cancel) {
                notice = nil
                if case .failed = model.status { Task { await leave() } }
            }
        } message: {
            Text(notice ?? "")
        }
        .fullScreenCover(isPresented: $showAnalysis) {
            NavigationStack {
                LiveSessionAnalysisView(session: session, userID: userID) {
                    showAnalysis = false
                    dismiss()
                }
            }
        }
        .onChange(of: model.status) { _, status in
            if case .failed(let message) = status {
                notice = "Couldn't connect to the AI opponent. \(message)"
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
        }
    }

    // MARK: - Lobby

    private var lobby: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("DEBATE TOPIC")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(topic.question)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(HomeColor.text)
                    HStack(spacing: 8) {
                        sideChip("You · Affirmative", fill: HomeColor.olive)
                        sideChip("AI · Negative", fill: HomeColor.lavender)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AIDebateColor.prompt.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                Text("Choose your opponent")
                    .font(.headline)
                    .foregroundStyle(HomeColor.text)

                VStack(spacing: 10) {
                    ForEach(Persona.debateOpponents) { option in
                        personaCard(option)
                    }
                }

                Label("\(model.turns.count) rounds · about \(SessionStructure.totalMinutes(for: .debate)) min. "
                      + "Speak out loud; the AI listens and answers on its turns.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    Task { await start() }
                } label: {
                    Text("Start debate")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(HomeColor.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sideChip(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(fill)
            .foregroundStyle(HomeColor.text)
            .clipShape(Capsule())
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
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HomeColor.text)
                    Text(option.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? HomeColor.purple : HomeColor.border)
            }
            .padding(12)
            .background(selected ? AIDebateColor.prompt.opacity(0.35) : Color.white)
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(selected ? HomeColor.purple : AIDebateColor.border, lineWidth: selected ? 1.5 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live

    private var liveView: some View {
        VStack(spacing: 16) {
            if model.status == .connecting {
                Spacer()
                ProgressView("Connecting to \(persona.name)...")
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
                .background(remaining <= 30 ? AIDebateColor.endCall : AIDebateColor.timer, in: Capsule())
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
            ZStack(alignment: .topTrailing) {
                tuxley
                    .resizable()
                    .scaledToFit()
                    .frame(height: 170)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.isAISpeaking {
                    Image(systemName: "wave.3.right")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(AIDebateColor.soundWave)
                        .symbolEffect(.variableColor.iterative)
                        .padding(.top, 70)
                        .padding(.trailing, 70)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 290)
            .background(AIDebateColor.stage)
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(AIDebateColor.border, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 24))

            selfView
                .frame(width: 110, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(AIDebateColor.border, lineWidth: 1.5))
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
                .background(AIDebateColor.stage)
        }
    }

    /// Mouth open while talking, closed otherwise. Uses the Figma mic poses once they're
    /// in the asset catalog (TuxleyMicOpen / TuxleyMicClosed); until then, the closest
    /// existing Tuxley art.
    private var tuxley: Image {
        let name: String
        if model.isAISpeaking {
            name = UIImage(named: "TuxleyMicOpen") != nil ? "TuxleyMicOpen" : "TuxleyHappy"
        } else if UIImage(named: "TuxleyMicClosed") != nil {
            name = "TuxleyMicClosed"
        } else {
            name = model.isAITurn ? "TuxleyThinking" : "TuxleyWave"
        }
        return Image(name)
    }

    private var promptCard: some View {
        let turn = model.turn
        let mine = !model.isAITurn
        return VStack(alignment: .leading, spacing: 6) {
            Text("Prompt")
                .font(.system(size: 18, weight: .bold))
            Text(topic.question)
                .font(.system(size: 16))
            Divider().overlay(HomeColor.text.opacity(0.2)).padding(.vertical, 2)
            Text(mine ? "Your turn · \(turn.floorLabel)" : "\(persona.name)'s turn · You: \(turn.otherLabel)")
                .font(.subheadline.weight(.semibold))
            Text(mine ? turn.floorTip : turn.otherTip)
                .font(.subheadline)
        }
        .foregroundStyle(HomeColor.text)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AIDebateColor.prompt, in: RoundedRectangle(cornerRadius: 20))
    }

    private var controls: some View {
        HStack(spacing: 28) {
            circleButton(model.isMuted ? "mic.slash.fill" : "mic.fill",
                         fill: model.isMuted ? AIDebateColor.camera : AIDebateColor.mic,
                         tint: model.isMuted ? HomeColor.text : .white,
                         label: model.isMuted ? "Unmute" : "Mute") {
                model.toggleMute()
            }
            circleButton(cameraOff ? "video.slash.fill" : "camera.fill",
                         fill: AIDebateColor.camera,
                         tint: HomeColor.text,
                         label: cameraOff ? "Turn camera on" : "Turn camera off") {
                cameraOff.toggle()
                recorder.cameraOff = cameraOff
            }
            circleButton("phone.down.fill", fill: AIDebateColor.endCall, tint: .white, label: "End session") {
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
        let last = model.turnIndex == model.turns.count - 1
        let title = model.isAITurn ? "Skip to next round" : (last ? "Finish debate" : "I'm done · Next round")
        return Button(title) { model.advance(from: model.turnIndex) }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(HomeColor.purple)
            .padding(.vertical, 4)
    }

    private func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - Flow

    private func start() async {
        do {
            try await recorder.prepare()
        } catch {
            notice = error.localizedDescription
            return
        }
        hasStarted = true
        startedAt = Date()
        model.onFinished = { Task { await wrapUp() } }

        // Save who the opponent was on the session.
        try? await Firestore.firestore().collection("Sessions").document(session.id).updateData([
            "aIOpponent": ["id": persona.id, "name": persona.name, "persona": persona.summary],
        ])

        await model.start(persona: persona, topic: topic, aiSide: "con")
        // Record after WebRTC has set up the audio session, so the capture shares it.
        if model.status == .live { recorder.startRecording() }
    }

    /// Ends the debate: save the recording, mark the session complete, show feedback.
    private func wrapUp() async {
        guard !isEnding else { return }
        guard let startedAt, Date().timeIntervalSince(startedAt) >= Self.minimumSeconds else {
            notice = "Debates need at least \(Int(Self.minimumSeconds)) seconds to be analyzed, so this one wasn't saved."
            await leave()
            return
        }
        isEnding = true
        model.stop()
        let file = await recorder.stopRecording()
        recorder.shutDown()

        guard let file else {
            notice = "Nothing was recorded, so there's no feedback for this debate."
            isEnding = false
            await leave()
            return
        }

        let sessionID = session.id
        try? await completeSession(sessionID: sessionID)
        let me = userID
        Task.detached {
            await RecordingFinisher.finish(files: RecordedFiles(local: file), sessionID: sessionID,
                                           myID: me, opponentID: nil, mode: .debate)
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
}
