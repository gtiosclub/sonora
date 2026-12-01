//
//  RecentSessionsView.swift
//  Sonora
//

import SwiftUI

/// Full history of a user's completed sessions, oldest → newest (descending).
/// Pushed from the "See more" button on the Home screen's Recent Sessions section.
struct RecentSessionsView: View {
    let userID: String

    @Environment(AuthManager.self) private var auth
    @State private var sessions: [Session] = []
    @State private var isLoading = true
    @State private var selectedSession: Session? = nil

    var body: some View {
        Group {
            if isLoading {
                loadingState
            } else if sessions.isEmpty {
                emptyState
            } else {
                sessionList
            }
        }
        .background(HomeColor.background.ignoresSafeArea())
        .navigationTitle("Recent Sessions")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(isPresented: Binding(
            get: { selectedSession != nil },
            set: { if !$0 { selectedSession = nil } }
        )) {
            if let session = selectedSession {
                LiveSessionAnalysisView(session: session, userID: userID,
                                        onFinish: { selectedSession = nil })
            }
        }
        .task {
            await loadSessions()
        }
    }

    // MARK: States

    private var loadingState: some View {
        VStack {
            Spacer()
            ProgressView()
                .tint(HomeColor.purple)
            Spacer()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Tuxley(mood: .wave)
                .frame(width: 80, height: 96)
                .accessibilityHidden(true)
            Text("No sessions yet")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(HomeColor.text)
            Text("Complete a session and it'll show up here.")
                .font(.system(size: 15))
                .foregroundStyle(HomeColor.inactive)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var sessionList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(sessions) { session in
                    Button {
                        selectedSession = session
                    } label: {
                        sessionRow(session)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    // MARK: Row

    private func sessionRow(_ session: Session) -> some View {
        HStack(spacing: 14) {
            Tuxley(mood: TuxleyMood(score: session.averageScore(for: userID) ?? 70))
                .padding(6)
                .frame(width: 44, height: 44)
                .background(HomeColor.background, in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(session.mode.homeTitle) · \(session.dayText)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    if let outcome = session.debateOutcome(for: userID) {
                        DebateOutcomeBadge(outcome: outcome)
                    }
                }
                Text(session.detailText(for: userID))
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(HomeColor.text)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
    }

    // MARK: Data

    private func loadSessions() async {
        isLoading = true
        sessions = (try? await HomeViewModel.fetchAllSessions(userId: userID)) ?? []
        isLoading = false
    }
}

#Preview {
    NavigationStack {
        RecentSessionsView(userID: "preview-user")
    }
    .environment(AuthManager())
}
