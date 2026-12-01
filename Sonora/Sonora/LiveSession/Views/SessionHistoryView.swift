//
//  SessionHistoryView.swift
//  Sonora
//
//  Created by Nidhi Nagumalla on 10/28/26.
//


import SwiftUI

/// Past sessions (opened from Profile): every completed session, newest first.
/// Same look as Past drills. Tap one for its analysis.
struct SessionHistoryView: View {
    private enum LoadState { case loading, loaded, failed }

    @Environment(AuthManager.self) private var auth
    @State private var sessions: [Session] = []
    @State private var opponentNames: [String: String] = [:]
    /// This user's overall score per session id, for sessions that have been analyzed.
    @State private var overalls: [String: Int] = [:]
    @State private var state: LoadState = .loading

    // No NavigationStack here: it's pushed from screens that already have one
    // (Profile, Developer tools), and a nested stack breaks navigation.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DrillTopBar(title: "Past sessions")

                switch state {
                case .loading:
                    ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity).padding(.top, 40)
                case .failed:
                    VStack(spacing: 8) {
                        Text("Couldn't load your sessions.")
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.inactive)
                        Button("Try again") { Task { await load() } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HomeColor.purple)
                    }
                    .frame(maxWidth: .infinity)
                    .drillCard()
                case .loaded where sessions.isEmpty:
                    HStack(spacing: 14) {
                        Tuxley(mood: .thinking)
                            .frame(width: 52, height: 60)
                        Text("No sessions yet. Finished sessions will show up here.")
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.inactive)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .drillCard()
                case .loaded:
                    VStack(spacing: 0) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            if index > 0 {
                                Divider().padding(.leading, 60)
                            }
                            NavigationLink {
                                SavedSessionAnalysisView(
                                    session: session,
                                    opponentName: session.opponentType == .human
                                        ? opponentNames[session.id] : nil
                                )
                            } label: {
                                row(session)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border.opacity(0.7)))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .refreshable { await load() }
    }

    private func row(_ session: Session) -> some View {
        HStack(spacing: 12) {
            Image(systemName: session.mode.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(HomeColor.purple)
                .frame(width: 34, height: 34)
                .background(Color(hex: 0xEDEBF8), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title(for: session))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HomeColor.text)
                    .lineLimit(1)
                Text(subtitle(for: session))
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let overall = overalls[session.id] {
                Text("\(overall)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(HomeColor.lavender.opacity(0.45), in: Capsule())
                    .accessibilityLabel("Score \(overall) out of 100")
            }
            Image(systemName: "chevron.right")
                .font(.caption2.bold())
                .foregroundStyle(HomeColor.inactive)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// "Interview" or "Debate vs alex".
    private func title(for session: Session) -> String {
        let opponent = session.opponentType == .ai ? "AI" : opponentNames[session.id]
        return opponent.map { "\(session.mode.title) vs \($0)" } ?? session.mode.title
    }

    /// "Nov 28, 2026 · 6 min" (the length only when it was recorded).
    private func subtitle(for session: Session) -> String {
        let date = session.sortDate.formatted(date: .abbreviated, time: .omitted)
        guard let seconds = session.durationSeconds, seconds >= 60 else { return date }
        return "\(date) · \(Int(seconds / 60)) min"
    }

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

        // Names and scores fill in after the list is up.
        async let names = Self.opponentNames(for: sessions, currentUserID: userID)
        async let scores = (try? await SessionHistoryService.skillScores(userID: userID)) ?? []
        opponentNames = await names
        let modes = Dictionary(sessions.map { ($0.id, $0.mode) }, uniquingKeysWith: { a, _ in a })
        overalls = Dictionary(await scores.map { score in
            let speechType = modes[score.id]?.speechType ?? .interview
            return (score.id, Int(SessionReviewModel.overall(of: score, speechType: speechType).rounded()))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// Opponent usernames, fetched once per opponent rather than once per session.
    private static func opponentNames(for sessions: [Session], currentUserID: String) async -> [String: String] {
        let opponentIDs = Set(sessions.compactMap { session -> String? in
            guard session.opponentType == .human else { return nil }
            return session.participants.first { $0 != currentUserID }
        })
        let usernames: [String: String] = await withTaskGroup(of: (String, String?).self) { group in
            for id in opponentIDs {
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
