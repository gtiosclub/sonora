import SwiftUI
import UIKit
import FirebaseFirestore

struct LiveSessionView: View {
    let session: Session
    /// Tears down the whole pairing flow (back to Home) once the user finishes
    /// reviewing their analysis. Supplied by `PairingSetupView`, which owns the
    /// navigation stack and the cover that presented it.
    var onExit: () -> Void = {}

    @Environment(AuthManager.self) private var auth
    @State private var opponent: User?

    private var currentUserId: String { auth.userID ?? "" }

    private var opponentID: String? {
        session.participants.first { $0 != auth.userID }
    }

    private var opponentName: String {
        session.opponentType == .ai
            ? "AI Practice Partner"
            : (opponent?.username ?? "your partner")
    }

    @ObservedObject private var agoraManager = AgoraManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var hasStarted = false
    @State private var isEnding = false
    @State private var sessionListener: ListenerRegistration?
    @State private var showFeedback = false
    @State private var showAnalysis = false

    // Live copy of the session doc (turnIndex / turnStartedAt change during the call)
    @State private var live: Session?
    @State private var joinedAt = Date()   // fallback clock if turnStartedAt isn't set yet
    @State private var partnerJoinedAt: Date?
    @State private var confirmLeaveEarly = false
    
    
    @State private var nudge: LiveNudge?
    private var isMyFloor: Bool { turns[turnIndex].floor == mySide }

    
    private var current: Session { live ?? session }
    private var turns: [SessionTurn] { SessionStructure.turns(for: session.mode) }
    private var turnIndex: Int { min(max(current.turnIndex ?? 0, 0), turns.count - 1) }
    private var turnStartedAt: Date { current.turnStartedAt ?? current.startTime ?? joinedAt }
    private var mySide: SessionSide { SessionStructure.side(for: currentUserId, in: current) }
    /// When the partner first showed up in the call. The session only counts once
    /// you've both been on it for `minimumSeconds`.
    private static let minimumSeconds: TimeInterval = 30
    /// A session shorter than this has essentially nothing to analyze, so it's discarded
    /// (not saved, uploaded, or scored) rather than completed. Measured as elapsed time
    /// since `startTime`, matching the `durationSeconds` that `completeSession` records.
    private static let minimumSaveSeconds: TimeInterval = 15

    private var channelName: String {
        "sonora-\(session.id)"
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
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        SessionGuidancePanel(
                            mode: session.mode,
                            prompt: current.prompt,
                            turns: turns,
                            turnIndex: turnIndex,
                            turnStartedAt: turnStartedAt,
                            mySide: mySide,
                            opponentName: opponentName,
                            onTimeUp: handleTimeUp,
                            onSwitch: handleSwitch
                        )

                        videoArea

                        Button(role: .destructive) {
                            Task { await wrapUp(markComplete: true) }
                        } label: {
                            Label("End session", systemImage: "phone.down.fill")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.red)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isEnding)
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            if let nudge {
                NudgeBanner(nudge: nudge)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .navigationTitle("Session")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: agoraManager.remoteUID) { _, uid in
            if uid != nil, partnerJoinedAt == nil { partnerJoinedAt = Date() }
            updateNudgeContext()                                   // new
        }
        .onChange(of: isMyFloor) { _, _ in updateNudgeContext() }  // new
        .onChange(of: isEnding) { _, _ in updateNudgeContext() }
        
        .confirmationDialog("Leave without finishing?", isPresented: $confirmLeaveEarly,
                            titleVisibility: .visible) {
            Button("Leave session", role: .destructive) { Task { await leaveEarly() } }
            Button("Keep practicing", role: .cancel) {}
        } message: {
            Text(partnerJoinedAt == nil
                 ? "\(opponentName) hasn't joined yet, so there's nothing to analyze. This session won't be saved."
                 : "Sessions need at least \(Int(Self.minimumSeconds)) seconds of practice to be analyzed. This one won't be saved.")
        }
        // Rate the opponent, then show the analysis.
        .sheet(isPresented: $showFeedback, onDismiss: { showAnalysis = true }) {
            OpponentFeedbackSheet(
                sessionId: session.id,
                raterId: currentUserId,
                opponentName: opponentName,
                mode: session.mode,
                onFinish: { showFeedback = false }
            )
            .interactiveDismissDisabled()
        }
        .fullScreenCover(isPresented: $showAnalysis) {
            NavigationStack {
                // Dismiss the whole pairing flow in one step. Toggling `showAnalysis`
                // *and* popping here races in SwiftUI — the pop gets dropped and the
                // "Saving session…" (isEnding) screen is left on top. Tearing down the
                // ancestor cover removes this view (and the analysis) together.
                LiveSessionAnalysisView(session: session, userID: currentUserId) {
                    onExit()
                }
            }
        }
        // The feedback screen's own back chevron (and a swipe-down) dismiss the cover
        // without going through `onExit`, which would strand the user on the
        // "Saving session…" screen. Route every close of the analysis back to Home.
        .onChange(of: showAnalysis) { _, isPresenting in
            if !isPresenting { onExit() }
        }
        .task {
            if session.opponentType == .human, let id = opponentID {
                opponent = try? await UserService.fetch(userID: id)
            }
        }
        .task {
            guard !hasStarted else { return }
            hasStarted = true
            guard await AgoraManager.requestPermissions() else { dismiss(); return }

            agoraManager.joinChannel(
                channelName: channelName,
                record: session.participants.first == auth.userID
            )
            agoraManager.nudgeEngine.setHandler { n in Task { @MainActor in show(n) } }
            agoraManager.nudgeEngine.setClearHandler { n in Task { @MainActor in clear(n) } }
            updateNudgeContext()
            
            if sessionListener == nil {
                sessionListener = listenToSession(sessionId: session.id) { result in
                    guard case .success(let updated) = result else { return }
                    Task { @MainActor in
                        live = updated   // <- this line was missing
                        if updated.status == .completed {
                            await wrapUp(markComplete: false)
                        } else if updated.status == .deleted {
                            await leaveEarly(markCancelled: false)
                        }
                    }
                }
            }
        }
        .onDisappear {
            agoraManager.leaveChannel()
            sessionListener?.remove()
            sessionListener = nil
            agoraManager.nudgeEngine.reset()
        }
        .navigationBarBackButtonHidden(true)
    }

    // Partner video large, your own camera as a small overlay.
    private var videoArea: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let remoteUID = agoraManager.remoteUID {
                    AgoraVideoView { view in
                        agoraManager.setupRemoteVideo(uid: remoteUID, view: view)
                    }
                } else {
                    Text("Waiting for \(opponentName) to join...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.gray.opacity(0.2))
                }
            }
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 12))


            AgoraVideoView { view in
                agoraManager.setupLocalVideo(view: view)
            }
            .frame(width: 90, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white, lineWidth: 2))
            .padding(8)
        }
    }

    // MARK: - Turn handling

    /// Timer hit zero. Both phones call this; advanceTurn only applies once.
    private func handleTimeUp() {
        let index = turnIndex
        if index + 1 < turns.count {
            Task { try? await advanceTurn(sessionID: session.id, from: index, turnCount: turns.count) }
        } else if mySide == .a {
            // Final turn over: only one side marks complete (avoids double-counting).
            // The other phone ends via the session listener.
            Task { await wrapUp(markComplete: true) }
        }
    }
    
    private func updateNudgeContext() {
        let partnerThere = agoraManager.remoteUID != nil || session.opponentType == .ai
        print("🧭 Nudge: view updating context partnerThere=\(partnerThere) isEnding=\(isEnding) isMyFloor=\(isMyFloor)")

        agoraManager.nudgeEngine.setContext(
            active: partnerThere && !isEnding,
            isMyFloor: isMyFloor,
            checkLongAnswer: session.mode == .interview)
    }

    private func show(_ n: LiveNudge) {
        print("🧭 Nudge: view showing \(n.rawValue)")
        UINotificationFeedbackGenerator().notificationOccurred(.warning)   // new
        withAnimation { nudge = n }
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)              // was 6s
            if nudge == n { withAnimation { nudge = nil } }
        }
    }

    private func clear(_ n: LiveNudge) {
        print("🧭 Nudge: view clearing \(n.rawValue)")
        if nudge == n { withAnimation { nudge = nil } }
    }
    /// The person with the floor taps "I'm done".
    private func handleSwitch() {
        let index = turnIndex
        if index + 1 < turns.count {
            Task { try? await advanceTurn(sessionID: session.id, from: index, turnCount: turns.count) }
        } else {
            Task { await wrapUp(markComplete: true) }
        }
    }

    private func wrapUp(markComplete: Bool) async {
        guard !isEnding else { return }

        // Too short to be worth anything: discard instead of saving. Only the side that
        // ends the session makes this call (markComplete); the other phone follows via the
        // session listener when it sees the doc marked deleted by leaveEarly.
        if markComplete, isTooShortToSave {
            await leaveEarly()
            return
        }

        isEnding = true
        let sessionID = session.id

        let files = await agoraManager.stopRecording()
        agoraManager.leaveChannel()
        if markComplete { try? await completeSession(sessionID: sessionID) }

        let mode = session.mode
        Task.detached { await RecordingFinisher.finish(files: files, sessionID: sessionID,
                                                       myID: auth.userID,
                                                       opponentID: opponentID,
                                                       mode: mode) }
        presentFeedback()
    }

    /// Both of you were in the call long enough for it to count as a session.
    private var hasEnoughToSave: Bool {
        guard let partnerJoinedAt else { return false }
        return Date().timeIntervalSince(partnerJoinedAt) >= Self.minimumSeconds
    }

    /// The session ran for less than `minimumSaveSeconds`, so there's nothing to save.
    /// Defaults to saving if the start time is somehow missing (safer than dropping it).
    private var isTooShortToSave: Bool {
        guard let start = current.startTime else { return false }
        return Date().timeIntervalSince(start) < Self.minimumSaveSeconds
    }

    /// Leaves a session that never really happened: nothing is uploaded, it isn't
    /// counted as completed, and no opponent rating is asked for.
    private func leaveEarly(markCancelled: Bool = true) async {
        guard !isEnding else { return }
        isEnding = true
        let files = await agoraManager.stopRecording()
        [files.local, files.remote].compactMap { $0 }
            .forEach { try? FileManager.default.removeItem(at: $0) }
        agoraManager.leaveChannel()
        sessionListener?.remove()
        sessionListener = nil
        if markCancelled {
            try? await Firestore.firestore().collection("Sessions").document(session.id)
                .updateData(["status": Session.Status.deleted.rawValue])
        }
        dismiss()
    }

    private func presentFeedback() {
        if session.opponentType == .human {
            showFeedback = true
        } else {
            showAnalysis = true
        }
    }
}

struct AgoraVideoView: UIViewRepresentable {
    let setup: (UIView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black

        DispatchQueue.main.async {
            setup(view)
        }

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
