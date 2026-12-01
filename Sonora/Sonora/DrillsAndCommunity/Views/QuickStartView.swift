//
//  QuickStartView.swift
//  Sonora
//

import SwiftUI

/// The Practice tab: start a session with AI or a person, or open the drills.
struct QuickStartView: View {
    private enum Partner: String, Identifiable {
        case ai = "AI partner"
        case live = "Live person"
        var id: String { rawValue }
    }

    @Environment(AuthManager.self) private var auth
    @State private var pairingPartner: Partner?
    /// The newest completed sessions (from the same history Past sessions shows).
    /// nil until the first load finishes.
    @State private var recentSessions: [Session]?
    /// id of the session whose analysis is pushed.
    @State private var openedSessionID: String?
    /// Skips the first `onAppear` (the `.task` already loads then).
    @State private var hasAppeared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Quick Start")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                HStack(spacing: 12) {
                    Button { pairingPartner = .ai } label: {
                        sessionCard(
                            title: "AI Opponent",
                            subtitle: "Practice with AI in real time",
                            icon: "sparkles",
                            fill: Color(hex: 0xE4EAD3),
                            border: HomeColor.olive,
                            arrow: HomeColor.olive
                        )
                    }
                    Button { pairingPartner = .live } label: {
                        sessionCard(
                            title: "Live Pairing",
                            subtitle: "Match with a friend",
                            icon: "person.2",
                            fill: HomeColor.lavender,
                            border: HomeColor.purple,
                            arrow: HomeColor.purple
                        )
                    }
                }
                .buttonStyle(.plain)

                NavigationLink {
                    PracticeView()
                } label: {
                    drillsCard
                }
                .buttonStyle(.plain)

                recentSessionsSection

                encouragementCard
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $pairingPartner) { partner in
            PairingSetupView(initialPartner: partner.rawValue)
        }
        .navigationDestination(item: $openedSessionID) { id in
            if let userID = auth.userID, let session = recentSessions?.first(where: { $0.id == id }) {
                LiveSessionAnalysisView(session: session, userID: userID,
                                        onFinish: { openedSessionID = nil })
            }
        }
        .task(id: auth.userID) { await loadRecentSessions() }
        .onAppear {
            // Coming back from a session: show it without relaunching.
            if hasAppeared { Task { await loadRecentSessions() } }
            hasAppeared = true
        }
    }

    private func loadRecentSessions() async {
        guard let userID = auth.userID else { return }
        if let sessions = try? await SessionHistoryService.fetchCompletedSessions(userID: userID) {
            recentSessions = Array(sessions.prefix(3))   // newest first
        } else if recentSessions == nil {
            recentSessions = []
        }
    }

    // MARK: Recent sessions

    private var recentSessionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent sessions")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                Spacer()
                if let recentSessions, !recentSessions.isEmpty {
                    NavigationLink("See all") { SessionHistoryView() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HomeColor.purple)
                }
            }

            if let recentSessions {
                if recentSessions.isEmpty {
                    Text("No sessions yet — start one above!")
                        .font(.subheadline)
                        .foregroundStyle(HomeColor.inactive)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
                } else {
                    ForEach(recentSessions) { session in
                        Button { openedSessionID = session.id } label: {
                            RecentSessionRow(session: session, userID: auth.userID)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ProgressView()
                    .tint(HomeColor.purple)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
        }
    }

    // MARK: Cards

    private func sessionCard(title: String, subtitle: String, icon: String,
                             fill: Color, border: Color, arrow: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HomeColor.purple)
                .frame(width: 36, height: 36)
                .background(.white, in: Circle())
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(HomeColor.purple)
            HStack(alignment: .bottom) {
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.purple)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                arrowCircle(arrow)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .background(fill, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(border, lineWidth: 1))
    }

    private var drillsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HomeColor.orange)
                .frame(width: 36, height: 36)
                .background(.white, in: Circle())
            Text("Practice Drills")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(HomeColor.orange)
            HStack(alignment: .bottom) {
                Text("Practice and improve your speech!")
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.orange)
                Spacer(minLength: 4)
                arrowCircle(HomeColor.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.yellow, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(HomeColor.orange, lineWidth: 1))
    }

    private func arrowCircle(_ color: Color) -> some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 36, height: 36)
            .background(color, in: Circle())
    }

    private var encouragementCard: some View {
        HStack(spacing: 14) {
            Tuxley(mood: .happy)
                .frame(width: 84, height: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text("Small steps,\nbig progress!")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(HomeColor.text)
                Text("Keep going, you're doing great!")
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.text)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(hex: 0xFFF3D6), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(HomeColor.orange, lineWidth: 1))
    }
}

#Preview {
    NavigationStack {
        QuickStartView()
    }
    .environment(AuthManager())
}
