//
//  SessionHistoryView.swift
//  Sonora
//

import SwiftUI

/// Past sessions (opened from Profile): every completed session, newest first.
/// Same look as Past drills. Tap one for its analysis.
struct SessionHistoryView: View {
    private enum LoadState { case loading, loaded, failed }

    @Environment(AuthManager.self) private var auth
    @State private var sessions: [Session] = []
    @State private var state: LoadState = .loading
    @State private var partnerNames: [String: String] = [:]
    @State private var selectedSession: Session?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DrillTopBar(title: "Past Sessions")

                if state == .loaded, !sessions.isEmpty {
                    HistoryCountPill(text: "⚡ \(sessions.count) sessions", tint: HomeColor.lavender)
                }

                switch state {
                case .loading:
                    ProgressView()
                        .tint(HomeColor.purple)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                case .failed:
                    HistoryMessageCard(mood: .thinking,
                                       message: "Couldn't load your sessions.",
                                       onRetry: { Task { await load() } })
                case .loaded where sessions.isEmpty:
                    HistoryMessageCard(mood: .wave,
                                       message: "No sessions yet. Completed sessions will show up here.")
                case .loaded:
                    VStack(spacing: 12) {
                        ForEach(sessions) { session in
                            sessionCard(session)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(
            get: { selectedSession != nil },
            set: { if !$0 { selectedSession = nil } }
        )) {
            if let session = selectedSession {
                // The saved-session screen loads this user's stored scores right away (no
                // re-upload/re-analysis) and has its own back arrow — unlike the live
                // post-session flow, which polls, downloads, and re-runs the pipeline.
                SavedSessionAnalysisView(session: session,
                                         opponentName: partnerNames[session.id])
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: - Card

    private func sessionCard(_ session: Session) -> some View {
        Button {
            selectedSession = session
        } label: {
            HistoryRowLayout {
                Tuxley(mood: TuxleyMood(score: session.overallScore(for: auth.userID) ?? 70))
                    .padding(5)
                    .frame(width: 44, height: 44)
                    .background(HomeColor.background, in: Circle())
            } content: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(session.mode.homeTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(HomeColor.text)
                        if let outcome = session.debateOutcome(for: auth.userID) {
                            DebateOutcomeBadge(outcome: outcome)
                        }
                    }
                    Text(session.detailText(for: auth.userID))
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)

                    if let line = partnerLine(for: session) {
                        HStack(spacing: 5) {
                            Image(systemName: session.mode == .debate ? "person.2.fill" : "person.fill")
                                .font(.caption2)
                                .foregroundStyle(HomeColor.purple)
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(HomeColor.inactive)
                        }
                    }
                }
            } trailing: {
                HistoryDateLabel(date: session.startTime ?? session.createdAt)
            }
        }
        .buttonStyle(.plain)
        .glassCard(cornerRadius: 18, interactive: true)
    }

    // MARK: - Helpers

    private func partnerLine(for session: Session) -> String? {
        switch session.opponentType {
        case .ai:   return session.mode == .debate ? "vs AI Opponent" : nil
        case .human:
            guard let name = partnerNames[session.id] else { return nil }
            return session.mode == .debate ? "vs \(name)" : "with \(name)"
        default:    return nil
        }
    }

    // MARK: - Data

    private func load() async {
        guard let userID = auth.userID else {
            state = .failed
            return
        }
        if sessions.isEmpty { state = .loading }
        do {
            sessions = try await SessionHistoryService.fetchCompletedSessions(userID: userID)
            state = .loaded
        } catch {
            print("Loading past sessions failed: \(error)")
            state = sessions.isEmpty ? .failed : .loaded
            return
        }

        // Partner names fill in after the list is up.
        partnerNames = await Self.partnerNames(for: sessions, currentUserID: userID)
    }

    /// Partner usernames, fetched once per partner rather than once per session.
    /// Also used by Home's Recent sessions, so both open the same screen with the same name.
    static func partnerNames(for sessions: [Session], currentUserID: String) async -> [String: String] {
        let partnerIDs = Set(sessions.compactMap { session -> String? in
            guard session.opponentType == .human else { return nil }
            return session.participants.first { $0 != currentUserID }
        })
        let usernames: [String: String] = await withTaskGroup(of: (String, String?).self) { group in
            for id in partnerIDs {
                group.addTask { (id, try? await UserService.fetch(userID: id)?.username) }
            }
            var found: [String: String] = [:]
            for await (id, name) in group { if let name { found[id] = name } }
            return found
        }
        var names: [String: String] = [:]
        for session in sessions where session.opponentType == .human {
            if let id = session.participants.first(where: { $0 != currentUserID }),
               let name = usernames[id] {
                names[session.id] = name
            }
        }
        return names
    }
}
