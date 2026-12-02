//
//  HomeView.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/12/26.
//

import SwiftUI

/// Colors from the home page Figma
enum HomeColor {
    static let background = Color(hex: 0xFFFDF7)
    static let purple = Color(hex: 0x4F4A7A)
    static let text = Color(hex: 0x1F1F24)
    static let olive = Color(hex: 0xA6B36A)
    static let lavender = Color(hex: 0xC7C5E3)
    static let yellow = Color(hex: 0xF8DFA2)
    static let border = Color(hex: 0xC9C9D3)
    static let track = Color(hex: 0xE8E8E8)
    static let inactive = Color(hex: 0x8E8FA3)
    static let orange = Color(hex: 0xE2703A)
}

struct HomeView: View {
    private enum Partner: String, Identifiable {
        case ai = "AI partner"
        case live = "Live person"
        var id: String { rawValue }
    }

    /// Same factory the Profile tab uses. Set by MainTabView.
    /// Declared before `onOpenProfile`, so it comes first in the call.
    var makeProgressViewModel: (() -> SpeakingProgressViewModel)? = nil
    /// Opens the Profile tab (set by MainTabView). Tapped from the avatar in the header.
    var onOpenProfile: () -> Void = {}

    @Environment(AuthManager.self) private var auth
    @State private var viewModel = HomeViewModel()
    @Environment(\.friendshipService) private var friendshipService
    @State private var pairingPartner: Partner?
    /// id of the session whose analysis is pushed.
    @State private var openedSessionID: String?
    /// Partner usernames for the recent sessions, keyed by session id.
    @State private var partnerNames: [String: String] = [:]
    @State private var showNotifications = false
    @State private var pendingRequests = 0
    /// Built once from `makeProgressViewModel`, so it isn't recreated on every redraw.
    @State private var progressViewModel: SpeakingProgressViewModel?
    /// Opens the full Speaking Progress screen from the small card.
    @State private var showProgress = false
    /// Skips the first `onAppear` (the `.task` already loads then); reloads on later
    /// reappears, e.g. returning from a just-finished session.
    @State private var hasAppeared = false

    private var initials: String {
        String((auth.currentUser?.displayName ?? "there").prefix(1)).uppercased()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                statPills
                practiceBanner
                section("Quick start") { quickStart }
                recentSessionsBlock
                section("Your progress") { encouragementCard }
                progressCard
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: auth.userID) {
            if let userId = auth.userID {
                await viewModel.load(userId: userId)
            }
        }
        .onAppear {
            // Refresh when coming back to Home (the `.task` only re-runs when userID changes),
            // so a session or drill finished elsewhere shows up without relaunching.
            if hasAppeared, let userId = auth.userID {
                Task { await viewModel.load(userId: userId) }
            }
            hasAppeared = true
        }
        .fullScreenCover(item: $pairingPartner) { partner in
            PairingSetupView(initialPartner: partner.rawValue)
        }
        .task(id: viewModel.recentSessions?.map(\.id)) {
            guard let userID = auth.userID, let sessions = viewModel.recentSessions else { return }
            partnerNames = await SessionHistoryView.partnerNames(for: sessions, currentUserID: userID)
        }
        .navigationDestination(item: $openedSessionID) { id in
            // Same screen as Profile → Past Sessions: the stored scores load right away,
            // instead of the live post-session flow that downloads and re-analyzes the recording.
            if let session = viewModel.recentSessions?.first(where: { $0.id == id }) {
                SavedSessionAnalysisView(session: session, opponentName: partnerNames[session.id])
            }
        }
        .navigationDestination(isPresented: $showNotifications) {
            if let friendshipService {
                FriendRequestsView(viewModel: FriendRequestsViewModel(service: friendshipService),
                                   service: friendshipService)
            }
        }
        .navigationDestination(isPresented: $showProgress) {
            if let progressViewModel {
                SpeakingProgressView(viewModel: progressViewModel, initials: initials)
            } else {
                ProgressView().tint(HomeColor.purple)
            }
        }
        .onChange(of: showNotifications) { _, isOpen in
            if !isOpen { Task { await loadPending() } }
        }
        .task { await loadPending() }
        .task {
            if progressViewModel == nil {
                if let factory = makeProgressViewModel {
                    progressViewModel = factory()
                } else if let userID = auth.userID {
                    progressViewModel = SpeakingProgressViewModel(userId: userID)
                }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        let name = auth.currentUser?.displayName ?? "there"
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(greeting),")
                    .font(.system(size: 18))
                    .foregroundStyle(HomeColor.text)
                Text(name)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
            }
            Spacer()
            if let friendshipService {
                Button { showNotifications = true } label: {
                    Image(systemName: pendingRequests > 0 ? "bell.badge.fill" : "bell")
                        .font(.system(size: 20))
                        .foregroundStyle(HomeColor.purple)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pendingRequests > 0 ? "\(pendingRequests) friend requests" : "Notifications")
            }
            Button(action: onOpenProfile) {
                UserAvatar(userId: auth.userID, size: 46) {
                    Text(name.prefix(1).uppercased())
                        .font(.headline)
                        .foregroundStyle(HomeColor.olive)
                        .frame(width: 46, height: 46)
                        .background(Color(hex: 0xE9F0DF), in: Circle())
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your profile")
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case ..<12: return "Good morning"
        case ..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }
    
    private func openProgress() {
        if progressViewModel == nil {
            if let factory = makeProgressViewModel {
                progressViewModel = factory()
            } else if let userID = auth.userID {
                progressViewModel = SpeakingProgressViewModel(userId: userID)
            }
        }
        showProgress = true
    }

    private func loadPending() async {
        guard let friendshipService else { return }
        pendingRequests = (try? await friendshipService.incomingRequests().count) ?? 0
    }

    private var statPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("🔥 \(auth.currentUser?.streak ?? 0) day streak", HomeColor.yellow)
                pill("⚡ \(viewModel.completedSessionCount) sessions", HomeColor.lavender)
                pill("🎯 \(viewModel.completedDrillCount) drills", Color(hex: 0xE4EAD3))
            }
        }
        // Lets the glass pills' soft shadow spill past the row instead of
        // being cut into a box.
        .scrollClipDisabled()
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(HomeColor.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .glassEffect(.regular.tint(color), in: .capsule)
    }

    // MARK: Banner

    private var practiceBanner: some View {
        // Practice Drills: today's recommended drills for the weakest skills.
        NavigationLink { PracticeView() } label: {
            HStack(spacing: 16) {
                TuxelyWaveView()
                    .frame(width: 80, height: 96)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Do a quick drill")
                        .font(.system(size: 18, weight: .bold))
                    Text("Short drills for your weakest skills")
                        .font(.system(size: 14, weight: .semibold))
                        .opacity(0.7)
                }
                .foregroundStyle(HomeColor.purple)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 22, tint: HomeColor.lavender, interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: Sections

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(HomeColor.text)
            content()
        }
    }

    private var quickStart: some View {
        HStack(spacing: 12) {
            Button { pairingPartner = .ai } label: {
                sessionCard(
                    title: "AI Opponent",
                    subtitle: "Practice with AI in real time",
                    icon: "sparkles",
                    fill: Color(hex: 0xE4EAD3),
                    arrow: HomeColor.olive
                )
            }
            Button { pairingPartner = .live } label: {
                sessionCard(
                    title: "Live Pairing",
                    subtitle: "Match with a friend",
                    icon: "person.2",
                    fill: ProfilePalette.lightApricot.opacity(0.6),
                    arrow: HomeColor.orange
                )
            }
        }
        .buttonStyle(.plain)
    }

    private func sessionCard(title: String, subtitle: String, icon: String,
                             fill: Color, arrow: Color) -> some View {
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
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(arrow, in: Circle())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .glassCard(cornerRadius: 22, tint: fill, interactive: true)
    }

    // MARK: Recent sessions

    private var recentSessionsBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent sessions")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(HomeColor.text)
                Spacer()
                if let sessions = viewModel.recentSessions, !sessions.isEmpty {
                    NavigationLink("See all") { SessionHistoryView() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HomeColor.purple)
                }
            }

            if let sessions = viewModel.recentSessions {
                if sessions.isEmpty {
                    Text("No sessions yet — start one above!")
                        .font(.subheadline)
                        .foregroundStyle(HomeColor.inactive)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard(cornerRadius: 18)
                } else {
                    ForEach(sessions) { session in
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

    // MARK: Progress card

    /// Small summary of the latest scores. Tapping opens the full Speaking Progress screen.
    private var progressCard: some View {
        Button { openProgress() } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Speaking progress")
                        .font(.system(size: 17, weight: .bold))
                    Spacer()
                    Text("View all")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(HomeColor.purple)

                if let best = viewModel.strongestSkill {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(best.name)
                                .font(.system(size: 14))
                                .foregroundStyle(HomeColor.purple)
                            Spacer()
                            Text("\(best.score)")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(HomeColor.text)
                        }
                        HomeProgressBar(score: best.score, color: HomeColor.olive)
                    }

                    HStack(spacing: 10) {
                        ForEach(Array(viewModel.weakestSkills.enumerated()), id: \.offset) { index, skill in
                            VStack(spacing: 8) {
                                Text(skill.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .foregroundStyle(index == 0 ? HomeColor.purple : Color(hex: 0x5E7A3A))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(index == 0 ? Color(hex: 0xEDEBF8) : Color(hex: 0xE6EED8),
                                                in: Capsule())
                                HomeProgressBar(score: skill.score, color: HomeColor.yellow)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    Text("Finish a session to see your skill scores here.")
                        .font(.subheadline)
                        .foregroundStyle(HomeColor.inactive)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 22)
        }
        .buttonStyle(.plain)
    }

    // MARK: Encouragement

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
        HomeView()
    }
    .environment(AuthManager())
}
