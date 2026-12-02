import SwiftUI
import Combine
import FirebaseFirestore

// Screen 2: Waiting
struct WaitingView: View {
    let mode: Session.Mode
    let topic: DebateTopic?
    let matchingStartedAt: Date
    let onSessionUpdate: (Session) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AuthManager.self) private var auth

    @State private var elapsedSeconds = 0
    @State private var showAIPrompt = false
    @State private var showAIError = false
    @State private var isWaiting = true
    @State private var hasReachedDeadline = false
    @State private var hasPromptedForEmptyQueue = false
    @State private var isClaimingMatch = false
    @State private var pendingCandidateUpdate: [WaitingUser]?

    @State private var sessionListener: ListenerRegistration?
    @State private var queueListener: ListenerRegistration?
    @State private var listenerError: String?
    @State private var routedSessionId: String?
    @State private var tip = ""

    private let matchingDeadline = 120
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(
        mode: Session.Mode,
        topic: DebateTopic? = nil,
        matchingStartedAt: Date = Date(),
        onSessionUpdate: @escaping (Session) -> Void = { _ in }
    ) {
        self.mode = mode
        self.topic = topic
        self.matchingStartedAt = matchingStartedAt
        self.onSessionUpdate = onSessionUpdate
    }

    var body: some View {
        AppLayout(
            backgroundColor: HomeColor.background
        ) {
            VStack(spacing: 20) {
                Text("Searching...")
                    .font(.system(size: 32, weight: .bold))
//                    .foregroundColor(
//                        Color(red: 36.0 / 255, green: 36.0 / 255, blue: 36.0 / 255)
//                    )
                    .foregroundStyle(HomeColor.text)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 35)

                Image("Waiting")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 280)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)

                Text("Estimated wait time: 2 mins")
                    .font(.system(size: 16))
//                    .foregroundColor(
//                        Color(red: 36.0 / 255, green: 36.0 / 255, blue: 36.0 / 255)
//                    )
                    .foregroundStyle(HomeColor.text)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 5)

                if let listenerError {
                    Text(listenerError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(alignment: .center, spacing: 20) {
                    Image(systemName: "lightbulb")
                        .font(.system(size: 36))
//                        .foregroundColor(
//                            Color(red: 36.0 / 255, green: 36.0 / 255, blue: 36.0 / 255)
//                        )
                        .foregroundStyle(HomeColor.text)

                    Text("Tip: \(tip)")
                        .font(.system(size: 20))
//                        .foregroundColor(
//                            Color(red: 36.0 / 255, green: 36.0 / 255, blue: 36.0 / 255)
//                        )
                        .foregroundStyle(HomeColor.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 26)
                .frame(maxWidth: .infinity)
                .glassCard(cornerRadius: 28, tint: HomeColor.lavender)
//                .glassCard(cornerRadius: 28, tint: Color(red: 196.0 / 255, green: 195.0 / 255, blue: 227.0 / 255))

                Spacer()

                Button(action: leaveQueue) {
                    Text("Cancel")
                        .font(.system(size: 20, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 18)
                                .background(
                                    Color(red: 241.0 / 255, green: 100.0 / 255, blue: 46.0 / 255)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 22))
                        }
                        .buttonStyle(.plain)
            }
        }
        .navigationBarBackButtonHidden(true)
        .alert("No live match is available", isPresented: $showAIPrompt) {
            Button("Practice with AI") {
                isWaiting = false
                stopListening()
                Task { await switchToAI() }
            }
            Button("Leave queue", role: .destructive, action: leaveQueue)
            Button("Keep waiting", role: .cancel) { }
        } message: {
            Text("There isn't a compatible person in the queue right now. Would you like to practice with AI or leave the queue?")
        }
        .alert("Unable to Start AI Practice", isPresented: $showAIError) {
            Button("OK") { dismiss() }
        } message: {
            Text("Something went wrong while starting your AI session. Please try again.")
        }
        .onReceive(timer) { _ in
            guard isWaiting else { return }

            elapsedSeconds = max(0, Int(Date().timeIntervalSince(matchingStartedAt)))
            guard elapsedSeconds >= matchingDeadline, !hasReachedDeadline else { return }

            hasReachedDeadline = true
            Task { await matchBestAvailableCandidate() }
        }
        .onAppear {
            if tip.isEmpty { tip = WaitingTips.next(for: mode) }
            isWaiting = true
            elapsedSeconds = max(0, Int(Date().timeIntervalSince(matchingStartedAt)))
            startListeningForSession()
            startListeningForCandidates()
        }
        .onDisappear {
            isWaiting = false
            stopListening()
        }
    }

    // MARK: - Candidate selection

    private func handleCandidateUpdate(_ candidates: [WaitingUser]) async {
        guard isWaiting else { return }

        if isClaimingMatch {
            pendingCandidateUpdate = candidates
            return
        }
        
        guard !candidates.isEmpty else {
            if hasReachedDeadline && !hasPromptedForEmptyQueue {
                hasPromptedForEmptyQueue = true
                showAIPrompt = true
            }
            return
        }

        hasPromptedForEmptyQueue = false
        await tryMatching(candidates, requireThreshold: true)
    }

    private func matchBestAvailableCandidate() async {
        while isWaiting && isClaimingMatch {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard isWaiting, let userId = auth.userID else { return }

        do {
            // Another client can claim a candidate between the query and transaction,
            // so refresh once and try the current best candidates again.
            for _ in 0..<2 {
                let latestCandidates = try await findWaitingCandidates(
                    userId: userId,
                    mode: mode,
                    topic: topic
                )

                guard isWaiting else { return }
                if latestCandidates.isEmpty {
                    if !hasPromptedForEmptyQueue {
                            hasPromptedForEmptyQueue = true
                            showAIPrompt = true
                    }
                    return
                }

                await tryMatching(latestCandidates, requireThreshold: false)
                guard isWaiting else { return }
            }

            showAIPrompt = true
        } catch {
            listenerError = "Couldn't check the queue: \(error.localizedDescription)"
        }
    }

    private func tryMatching(_ candidates: [WaitingUser], requireThreshold: Bool) async {
        guard isWaiting, let userId = auth.userID else { return }
        guard !isClaimingMatch else {
            pendingCandidateUpdate = candidates
            return
        }

        isClaimingMatch = true
        defer {
            isClaimingMatch = false
            if let latestCandidates = pendingCandidateUpdate {
                pendingCandidateUpdate = nil
                Task { @MainActor in
                    await handleCandidateUpdate(latestCandidates)
                }
            }
        }

        let rankedCandidates: [(candidate: WaitingUser, score: Double)]
        do {
            rankedCandidates = try await rankWaitingCandidates(
                userID: userId,
                candidates: candidates
            )
        } catch {
            listenerError = "Couldn't calculate match scores: \(error.localizedDescription)"
            return
        }

        for rankedCandidate in rankedCandidates {
            if requireThreshold && rankedCandidate.score < matchSimilarityThreshold { break }

            do {
                guard let session = try await claimWaitingCandidate(
                    userId: userId,
                    candidate: rankedCandidate.candidate,
                    mode: mode,
                    topic: topic
                ) else { continue }

                guard session.id != routedSessionId else { return }
                routedSessionId = session.id
                isWaiting = false
                stopListening()
                onSessionUpdate(session)
                return
            } catch {
                listenerError = "Couldn't create a match: \(error.localizedDescription)"
                return
            }
        }
    }

    private func switchToAI() async {
        guard let userId = auth.userID else {
            showAIError = true
            return
        }

        do {
            try await cancelWaitingRequest(userId: userId)
            let session = try await createAISession(userId: userId, mode: mode, topic: topic)
            onSessionUpdate(session)   // router pushes .active
        } catch {
            print("Failed to switch to AI practice: \(error)")
            showAIError = true
        }
    }

    private func leaveQueue() {
        isWaiting = false
        stopListening()
        Task {
            if let userId = auth.userID {
                do {
                    try await cancelWaitingRequest(userId: userId)
                } catch {
                    print("Failed to remove user from queue: \(error)")
                }
            }
            dismiss()
        }
    }

    // MARK: - Listeners

    private func stopListening() {
        sessionListener?.remove()
        sessionListener = nil
        queueListener?.remove()
        queueListener = nil
    }

    private func startListeningForCandidates() {
        guard queueListener == nil, let userId = auth.userID else { return }

        queueListener = listenForWaitingCandidates(
            userId: userId,
            mode: mode,
            topic: topic
        ) { result in
            Task { @MainActor in
                switch result {
                case .success(let candidates):
                    await handleCandidateUpdate(candidates)
                case .failure(let error):
                    listenerError = "Couldn't listen for queue updates: \(error.localizedDescription)"
                }
            }
        }
    }

    private func startListeningForSession() {
        guard sessionListener == nil, let userId = auth.userID else { return }

        sessionListener = listenForUserSessions(userId: userId, since: matchingStartedAt) { result in
            Task { @MainActor in
                switch result {
                case .success(let sessions):
                    let live = sessions.filter { $0.status == .pending || $0.status == .active }
                    if live.isEmpty,
                       let ended = sessions.max(by: { $0.createdAt < $1.createdAt }),
                       [.completed, .declined, .deleted].contains(ended.status),
                       ended.id != routedSessionId {
                        routedSessionId = ended.id
                        leaveQueue()        // our queue entry was consumed by that match, so nothing is left to wait for
                        return
                    }
                    guard let session = sessions
                        .filter({ $0.status == .pending || $0.status == .active })
                        .max(by: { $0.createdAt < $1.createdAt }),
                          session.id != routedSessionId else { return }

                    routedSessionId = session.id
                    isWaiting = false
                    stopListening()
                    onSessionUpdate(session)
                case .failure(let error):
                    listenerError = "Couldn't listen for a match: \(error.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - Tips

/// Speaking tips shown while waiting for a match. A different one is picked
/// each time the waiting screen opens, never repeating the last one shown.
private enum WaitingTips {
    private static var lastTip: String?

    private static let general = [
        "Speak slightly slower than you think you need to!",
        "Pause instead of saying \"um\". Silence sounds confident.",
        "Take a deep breath before you start speaking.",
        "Lead with your main point, then back it up.",
        "Vary your pitch to keep your listener engaged.",
        "Short sentences are easier to follow than long ones.",
        "Smile while you talk. People can hear it in your voice.",
    ]

    private static func specific(to mode: Session.Mode) -> [String] {
        switch mode {
        case .interview:
            [
                "Use STAR: Situation, Task, Action, Result.",
                "Have a specific example ready for every answer.",
                "It's okay to take a moment to think before answering.",
            ]
        case .debate:
            [
                "Signpost your points: \"First... Second... Finally...\"",
                "Attack the argument, not the person.",
                "Jot down your opponent's main claims as they speak.",
            ]
        case .speech:
            [
                "Open with a hook: a question, story, or surprising fact.",
                "Tell them what you'll say, say it, then sum it up.",
                "End with one clear takeaway for your audience.",
            ]
        }
    }

    static func next(for mode: Session.Mode) -> String {
        let pool = (general + specific(to: mode)).filter { $0 != lastTip }
        let tip = pool.randomElement() ?? general[0]
        lastTip = tip
        return tip
    }
}
