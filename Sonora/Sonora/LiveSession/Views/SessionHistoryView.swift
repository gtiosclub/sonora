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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DrillTopBar(title: "Past Sessions")

                if isLoading {
                    ProgressView()
                        .tint(HomeColor.purple)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if let errorMessage {
                    HStack(spacing: 14) {
                        Tuxley(mood: .thinking)
                            .frame(width: 52, height: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Couldn't load your sessions.")
                                .font(.subheadline)
                                .foregroundStyle(HomeColor.inactive)
                            Button("Try again") { Task { await loadSessions() } }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(HomeColor.purple)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border.opacity(0.7)))
                } else if sessions.isEmpty {
                    HStack(spacing: 14) {
                        Tuxley(mood: .wave)
                            .frame(width: 52, height: 60)
                        Text("No sessions yet. Completed sessions will show up here.")
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.inactive)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border.opacity(0.7)))
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            if index > 0 { Divider().padding(.leading, 60) }
                            sessionRow(session)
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
        .navigationDestination(isPresented: Binding(
            get: { selectedSession != nil },
            set: { if !$0 { selectedSession = nil } }
        )) {
            if let session = selectedSession, let userID = auth.userID {
                LiveSessionAnalysisView(session: session, userID: userID,
                                        onFinish: { selectedSession = nil })
            }
        }
        .task { await loadSessions() }
        .refreshable { await loadSessions() }
    }

    // MARK: - Row

    private func sessionRow(_ session: Session) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Tuxley(mood: TuxleyMood(score: session.averageScore ?? 70))
                    .padding(5)
                    .frame(width: 44, height: 44)
                    .background(HomeColor.background, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.mode.homeTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                    Text(session.detailText)
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(session.historyDayText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HomeColor.purple)
                    Text(session.historyFullDate)
                        .font(.caption2)
                        .foregroundStyle(HomeColor.inactive)
                }
            }

            if let line = partnerLine(for: session) {
                HStack(spacing: 5) {
                    Image(systemName: session.mode == .debate ? "person.2.fill" : "person.fill")
                        .font(.caption2)
                        .foregroundStyle(HomeColor.purple)
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }
                .padding(.leading, 56)
            }

            HStack(spacing: 8) {
                Button {
                    selectedSession = session
                } label: {
                    Label("View Analysis", systemImage: "chart.bar.xaxis")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HomeColor.purple)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color(hex: 0xEDEBF8), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 56)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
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
                if let name = await resolvedPartnerName(for: session, currentUserID: userID) {
                    partnerNames[session.id] = name
                }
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
}

// MARK: - Date helpers

private extension Session {
    var historyDayText: String {
        let date = startTime ?? createdAt
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        if let days = Calendar.current.dateComponents([.day], from: date, to: .now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    var historyFullDate: String {
        (startTime ?? createdAt).formatted(.dateTime.month(.abbreviated).day().year())
    }
}

