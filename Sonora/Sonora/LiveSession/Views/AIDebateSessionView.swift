//
//  AIDebateSessionView.swift
//  Sonora
//

//  A debate against an AI persona. Pick an opponent, then debate it by voice
//  through the same rounds as a live debate. Your side is recorded and analyzed
//  like any other session when it ends.
//

import SwiftUI
import FirebaseFirestore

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
    @State private var confirmLeave = false
    @State private var notice: String?

    /// Shorter than this and there's nothing worth analyzing, same rule as live sessions.
    private static let minimumSeconds: TimeInterval = 30

    private var userID: String { auth.userID ?? "" }

    private var topic: DebateTopic {
        DebateTopic.allCases.first { $0.question == session.prompt } ?? .aiInEducation
    }

    var body: some View {
        AppLayout {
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
        .navigationTitle(hasStarted ? "Debate vs \(persona.name)" : "AI Debate")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !isEnding {
                    Button(hasStarted ? "Leave" : "Close") {
                        if hasStarted { confirmLeave = true } else { Task { await leave() } }
                    }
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
        // Silence the recording while the AI talks, with a short tail for the speaker's echo.
        .onChange(of: model.isAISpeaking) { _, speaking in
            if speaking {
                recorder.silenced = true
            } else {
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if !model.isAISpeaking { recorder.silenced = false }
                }
            }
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
                .background(HomeColor.lavender.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 12))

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
                        .clipShape(RoundedRectangle(cornerRadius: 8))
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
                PersonaAvatar(persona: option, size: 44, speaking: false)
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
            .background(selected ? HomeColor.lavender.opacity(0.3) : Color.white)
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? HomeColor.purple : HomeColor.border, lineWidth: selected ? 1.5 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live

    private var liveView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.status == .connecting {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Connecting to \(persona.name)...")
                            .font(.subheadline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    SessionGuidancePanel(
                        mode: .debate,
                        prompt: topic.question,
                        turns: model.turns,
                        turnIndex: model.turnIndex,
                        turnStartedAt: model.turnStartedAt,
                        mySide: model.userSide,
                        opponentName: persona.name,
                        onTimeUp: { model.advance(from: model.turnIndex) },
                        onSwitch: { model.advance(from: model.turnIndex) }
                    )

                    stage

                    if model.isAITurn {
                        Button {
                            model.advance(from: model.turnIndex)
                        } label: {
                            Label("Skip to next round", systemImage: "forward.fill")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .tint(HomeColor.purple)
                        .buttonStyle(.bordered)
                    }

                    transcriptCard
                }

                Button(role: .destructive) {
                    confirmLeave = true
                } label: {
                    Label("End session", systemImage: "phone.down.fill")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.red)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    /// The AI persona large, your own camera as a small overlay (same layout as a live call).
    private var stage: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 10) {
                PersonaAvatar(persona: persona, size: 96, speaking: model.isAISpeaking)
                Text(model.isAISpeaking ? "\(persona.name) is speaking"
                     : model.isUserSpeaking ? "Listening to you..."
                     : model.isAITurn ? "\(persona.name) is thinking..." : "\(persona.name) is listening")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(HomeColor.text)
                    .animation(.default, value: model.isAISpeaking)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 240)
            .background(HomeColor.lavender.opacity(0.25))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Group {
                if recorder.hasCamera {
                    CameraPreview(session: recorder.session)
                } else {
                    Image(systemName: "mic.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(HomeColor.inactive)
                }
            }
            .frame(width: 90, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white, lineWidth: 2))
            .padding(8)
        }
    }

    private var transcriptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TRANSCRIPT")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            let lines = model.transcript
            if lines.isEmpty {
                Text("What you and \(persona.name) say will show up here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(lines.suffix(8)) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.isAI ? persona.name : "You")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(line.isAI ? HomeColor.purple : HomeColor.olive)
                        Text(line.text)
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.text)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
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

/// Initials in a circle, with rings that pulse while the AI is talking.
private struct PersonaAvatar: View {
    let persona: Persona
    let size: CGFloat
    let speaking: Bool

    @State private var pulse = false

    private var initials: String {
        persona.name.replacingOccurrences(of: "The ", with: "")
            .split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }

    var body: some View {
        ZStack {
            if speaking {
                Circle()
                    .stroke(HomeColor.purple.opacity(0.35), lineWidth: 3)
                    .frame(width: size, height: size)
                    .scaleEffect(pulse ? 1.35 : 1)
                    .opacity(pulse ? 0 : 1)
            }
            Circle()
                .fill(HomeColor.purple)
                .frame(width: size, height: size)
            Text(initials)
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size * 1.4, height: size * 1.4)
        .onChange(of: speaking, initial: true) { _, isSpeaking in
            pulse = false
            guard isSpeaking else { return }
            withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}
