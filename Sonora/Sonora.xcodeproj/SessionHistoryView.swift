//
//  SessionHistoryView.swift
//  Sonora
//

import SwiftUI

struct SessionHistoryView: View {
    @Environment(AuthManager.self) private var auth

    @State private var sessions: [Session] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var partnerNames: [String: String] = [:]
    @State private var selectedSession: Session?
    @State private var rematchingSessionID: String?
    @State private var rematchMessage: String?

    var body: some View {
        Group {
            if isLoading {
                loadingState
            } else if let errorMessage {
                errorState(errorMessage)
            } else if sessions.isEmpty {
                emptyState
            } else {
                sessionList
            }
        }
        .background(HomeColor.background.ignoresSafeArea())
        .navigationTitle("Past Sessions")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(isPresented: Binding(
            get: { selectedSession != nil },
            set: { if !$0 { selectedSession = nil } }
        )) {
            if let session = selectedSession {
                SavedSessionAnalysisView(session: session)
            }
        }
        .alert(
            "Rematch",
            isPresented: Binding(
                get: { rematchMessage != nil },
                set: { if !$0 { rematchMessage = nil } }
            )
        ) {
            Button("OK") { rematchMessage = nil }
        } message: {
            Text(rematchMessage ?? "")
        }
        .task { await loadSessions() }
    }

    // MARK: - States

    private var loadingState: some View {
        VStack {
            Spacer()
            ProgressView()
                .tint(HomeColor.purple)
            Spacer()
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(HomeColor.inactive)
            Text("Couldn't Load Sessions")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(HomeColor.text)
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(HomeColor.inactive)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity)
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
                    sessionCard(session)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Card

    private func sessionCard(_ session: Session) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top row: avatar + mode/date + chevron
            HStack(spacing: 14) {
                Tuxley(mood: TuxleyMood(score: session.averageScore ?? 70))
                    .padding(6)
                    .frame(width: 44, height: 44)
                    .background(HomeColor.background, in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(session.mode.homeTitle) · \(session.dayText)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    Text(session.detailText)
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }

                Spacer()

                // Full date, right-aligned
                Text(session.fullDateText)
                    .font(.caption2)
                    .foregroundStyle(HomeColor.inactive)
            }

            // Partner / opponent line (debate or paired interview)
            if let partnerLine = partnerLine(for: session) {
                HStack(spacing: 6) {
                    Image(systemName: partnerLineIcon(for: session))
                        .font(.caption)
                        .foregroundStyle(HomeColor.purple)
                    Text(partnerLine)
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }
            }

            Divider()

            // Bottom row: View Analysis + optional Rematch
            HStack(spacing: 10) {
                Button {
                    selectedSession = session
                } label: {
                    Label("View Analysis", systemImage: "chart.bar.xaxis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HomeColor.purple)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(HomeColor.purple.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)

                if session.opponentType == .human {
                    Button {
                        Task { await rematch(session: session) }
                    } label: {
                        Group {
                            if rematchingSessionID == session.id {
                                ProgressView()
                                    .tint(HomeColor.purple)
                                    .frame(width: 60)
                            } else {
                                Label("Rematch", systemImage: "arrow.trianglehead.2.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(HomeColor.purple)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(HomeColor.purple.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(rematchingSessionID != nil)
                }

                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
    }

    // MARK: - Helpers

    private func partnerLine(for session: Session) -> String? {
        guard session.opponentType == .human else {
            // AI-only sessions with a single participant have no partner line
            return session.mode == .debate ? "vs AI Opponent" : nil
        }
        guard let name = partnerNames[session.id] else { return nil }
        return session.mode == .debate ? "vs \(name)" : "with \(name)"
    }

    private func partnerLineIcon(for session: Session) -> String {
        session.mode == .debate ? "person.2.fill" : "person.fill"
    }

    // MARK: - Data

    private func loadSessions() async {
        guard let userID = auth.userID else {
            errorMessage = "You must be signed in to view your sessions."
            isLoading = false
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            sessions = try await SessionHistoryService.fetchCompletedSessions(userID: userID)
            partnerNames = [:]
            for session in sessions {
                let name = await resolvedPartnerName(for: session, currentUserID: userID)
                if let name { partnerNames[session.id] = name }
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    private func resolvedPartnerName(for session: Session, currentUserID: String) async -> String? {
        guard session.opponentType == .human,
              let partnerID = session.participants.first(where: { $0 != currentUserID })
        else { return nil }

        return (try? await UserService.fetch(userID: partnerID))?.username
    }

    private func rematch(session: Session) async {
        guard let currentUserID = auth.userID else {
            rematchMessage = "You must be signed in to rematch."
            return
        }
        guard let opponentID = session.participants.first(where: { $0 != currentUserID }) else {
            rematchMessage = "Could not find your previous opponent."
            return
        }
        if session.mode == .debate &&
            (session.prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            rematchMessage = "This debate has no saved question, so a rematch cannot be created."
            return
        }

        rematchingSessionID = session.id
        defer { rematchingSessionID = nil }

        do {
            _ = try await inviteFriendToSession(
                fromUserId: currentUserID,
                toUserId: opponentID,
                mode: session.mode,
                prompt: session.prompt
            )
            rematchMessage = "Rematch invitation sent!"
        } catch {
            rematchMessage = "Failed to send invitation: \(error.localizedDescription)"
        }
    }
}

// MARK: - Session display helpers (profile history)

private extension Session {
    /// "Mon, Nov 24" – the full date shown on the card's top-right.
    var fullDateText: String {
        (startTime ?? createdAt).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}
