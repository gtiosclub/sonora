//
//  DrillListView.swift
//  Sonora
//
//  Created by Eshaan Dixit on 10/13/26.
//

import SwiftUI

enum DrillResponseMode: String, CaseIterable, Identifiable {
    case audio
    case video

    var id: Self { self }

    var title: String {
        switch self {
        case .audio: "Audio only"
        case .video: "Video"
        }
    }

    var icon: String {
        switch self {
        case .audio: "mic"
        case .video: "video"
        }
    }

    var hint: String {
        switch self {
        case .audio: "Records your voice only. Body language isn't scored."
        case .video: "Records your voice and camera."
        }
    }
}

extension Session.Mode {
    var title: String {
        switch self {
        case .debate: "Debate"
        case .interview: "Interview"
        case .speech: "Presentation"
        }
    }

    var nameWithArticle: String {
        switch self {
        case .debate: "a debate"
        case .interview: "an interview"
        case .speech: "a presentation"
        }
    }

    var icon: String {
        switch self {
        case .debate: "bubble.left.and.bubble.right"
        case .interview: "person.2"
        case .speech: "person.wave.2"
        }
    }

    var sampleSessions: [Session] {
        switch self {
        case .debate: DebateSessions.lastFive
        case .interview: InterviewSessions.lastFive
        case .speech: PresentationSessions.lastFive
        }
    }
}

extension Session {
    /// The session's prompt, else a short AI-generated title (SessionTitles), else
    /// "Interview practice" style fallback.
    var displayPrompt: String {
        let saved = (prompt ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let text = saved.isEmpty || saved.lowercased() == "unknown"
            ? (SessionTitles.cached(for: id) ?? "\(mode.title) practice")
            : saved
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    var detailLine: String {
        var parts = [(startTime ?? createdAt).formatted(.dateTime.month(.abbreviated).day())]
        if let length = durationText { parts.append(length) }
        switch mode {
        case .debate: parts.append(opponentType == .ai ? "vs AI" : "vs peer")
        case .interview: parts.append(opponentType == .ai ? "AI interviewer" : "Peer interviewer")
        case .speech: break
        }
        return parts.joined(separator: " · ")
    }

    /// "45 sec" / "6 min". Nil when unknown or clearly wrong (a session left open and
    /// completed much later can record days, so anything over 3 hours is hidden).
    var durationText: String? {
        guard let seconds = durationSeconds, seconds >= 1, seconds <= 3 * 3600 else { return nil }
        return seconds < 60 ? "\(Int(seconds)) sec" : "\(Int(seconds) / 60) min"
    }
}

extension SessionSkillScore {
    /// The scored skills by name. Content saved as 0 wasn't scored, so it's left out
    /// (otherwise it would always look like the weakest skill).
    var namedScores: [(name: String, score: Int)] {
        var list: [(name: String, score: Int)] = []
        if content.score > 0 { list.append(("Content", content.score)) }
        list += [("Clarity", clarity.score), ("Confidence", confidence.score),
                 ("Engagement", engagement.score)]
        return list
    }

    var weakest: (name: String, score: Int)? {
        namedScores.min { $0.score < $1.score }
    }

    var strongest: (name: String, score: Int)? {
        namedScores.max { $0.score < $1.score }
    }
}

struct DrillListView: View {
    let mode: Session.Mode

    private enum LoadState { case loading, loaded, failed }

    @Environment(AuthManager.self) private var auth
    @State private var sessions: [Session]
    @State private var loadState: LoadState
    @State private var selectedSessionId: String?
    @State private var responseMode: DrillResponseMode = .audio
    @State private var drill: DrillPrompt?
    @State private var isGenerating = false
    @State private var showDrill = false
    @State private var selectedStarterId: String?
    /// Set when the open drill is a starter drill rather than a generated one.
    @State private var activeStarter: StarterDrill?

    /// Loads the signed-in user's real sessions from Firestore. Pass
    /// `previewSessions` (e.g. `mode.sampleSessions`) to skip loading, for previews.
    init(mode: Session.Mode, previewSessions: [Session]? = nil) {
        self.mode = mode
        _sessions = State(initialValue: previewSessions ?? [])
        _loadState = State(initialValue: previewSessions == nil ? .loading : .loaded)
        _selectedSessionId = State(initialValue: previewSessions?.first?.id)
        _selectedStarterId = State(initialValue: mode.starterDrills.first?.id)
    }

    private func loadSessions() async {
        guard loadState != .loaded else { return }
        guard let userId = auth.userID else {
            loadState = .failed
            return
        }
        loadState = .loading
        do {
            sessions = try await DrillSessionStore.recentAnalyzedSessions(userId: userId, mode: mode)
            if selectedSession == nil {
                selectedSessionId = sessions.first?.id
            }
            loadState = .loaded
        } catch {
            print("Loading drill sessions failed: \(error)")
            loadState = .failed
        }
    }

    private var selectedSession: Session? {
        sessions.first { $0.id == selectedSessionId }
    }

    /// No sessions in this mode yet, so offer starter drills instead.
    private var showsStarters: Bool {
        loadState == .loaded && sessions.isEmpty
    }

    private var selectedStarter: StarterDrill? {
        mode.starterDrills.first { $0.id == selectedStarterId }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DrillTopBar(title: "\(mode.title) drills")

                DrillBanner(
                    mood: .wave,
                    title: "Practice your weak spots",
                    message: "Pick \(mode.nameWithArticle) and Tuxley will choose a quick drill for its weakest skill."
                )

                VStack(alignment: .leading, spacing: 12) {
                    DrillSectionHeader("Your recent \(mode.title.lowercased())s")
                    sessionList
                }

                if showsStarters {
                    VStack(alignment: .leading, spacing: 12) {
                        DrillSectionHeader("Starter drills")
                        starterList
                    }
                }

                if !sessions.isEmpty || showsStarters {
                    VStack(alignment: .leading, spacing: 12) {
                        DrillSectionHeader("Respond with")
                        ResponseModePicker(selection: $responseMode)
                        Text(responseMode.hint)
                            .font(.footnote)
                            .foregroundStyle(HomeColor.inactive)
                    }

                    Button {
                        if showsStarters {
                            startStarterDrill()
                        } else {
                            Task { await getDrill() }
                        }
                    } label: {
                        if showsStarters {
                            Label("Start drill", systemImage: "play.fill")
                        } else if isGenerating {
                            HStack(spacing: 8) {
                                ProgressView().tint(.white)
                                Text("Writing your drill…")
                            }
                        } else {
                            Label("Get drill", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(DrillPrimaryButtonStyle())
                    .disabled(showsStarters ? selectedStarter == nil : (selectedSession == nil || isGenerating))
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await loadSessions() }
        .refreshable {
            loadState = .loading
            await loadSessions()
        }
        .navigationDestination(isPresented: $showDrill) {
            if let activeStarter {
                DrillDetailView(
                    prompt: activeStarter.prompt,
                    starterMode: mode,
                    responseMode: responseMode,
                    drill: activeStarter.drill,
                    drillText: activeStarter.coachNote
                )
            } else if let selectedSession, let drill {
                DrillDetailView(
                    session: selectedSession,
                    responseMode: responseMode,
                    drill: drill.drill,
                    drillText: drill.drillContext
                )
            }
        }
    }

    @ViewBuilder
    private var sessionList: some View {
        switch loadState {
        case .loading:
            HStack(spacing: 10) {
                ProgressView().tint(HomeColor.purple)
                Text("Loading your \(mode.title.lowercased())s…")
                    .font(.subheadline)
                    .foregroundStyle(HomeColor.inactive)
            }
            .drillCard()
        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn't load your \(mode.title.lowercased())s.")
                    .font(.subheadline)
                    .foregroundStyle(HomeColor.inactive)
                Button("Try again") { Task { await loadSessions() } }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(HomeColor.purple)
            }
            .drillCard()
        case .loaded where sessions.isEmpty:
            HStack(spacing: 14) {
                Tuxley(mood: .thinking)
                    .frame(width: 52, height: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text("No \(mode.title.lowercased())s yet")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    Text("Start with a starter drill below. After you complete \(mode.nameWithArticle), drills will target its weakest skill.")
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .drillCard()
        case .loaded:
            VStack(spacing: 10) {
                ForEach(sessions) { session in
                    Button {
                        selectedSessionId = session.id
                    } label: {
                        SessionRow(session: session, isSelected: session.id == selectedSessionId)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var starterList: some View {
        VStack(spacing: 10) {
            ForEach(mode.starterDrills) { starter in
                Button {
                    selectedStarterId = starter.id
                } label: {
                    StarterDrillRow(starter: starter, isSelected: starter.id == selectedStarterId)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func startStarterDrill() {
        guard let selectedStarter else { return }
        activeStarter = selectedStarter
        showDrill = true
    }

    private func getDrill() async {
        guard let selectedSession else { return }
        activeStarter = nil
        isGenerating = true
        defer { isGenerating = false }

        drill = await DrillGenerator.generate(for: selectedSession)
        showDrill = true
    }
}

// Previews use the sample sessions so the screen can be designed without Firestore.
#Preview("New user (starter drills)") {
    NavigationStack {
        DrillListView(mode: .interview, previewSessions: [])
    }
    .environment(AuthManager())
}

#Preview("Debate") {
    NavigationStack {
        DrillListView(mode: .debate, previewSessions: Session.Mode.debate.sampleSessions)
    }
    .environment(AuthManager())
}

#Preview("Interview") {
    NavigationStack {
        DrillListView(mode: .interview, previewSessions: Session.Mode.interview.sampleSessions)
    }
    .environment(AuthManager())
}

#Preview("Presentation") {
    NavigationStack {
        DrillListView(mode: .speech, previewSessions: Session.Mode.speech.sampleSessions)
    }
    .environment(AuthManager())
}
