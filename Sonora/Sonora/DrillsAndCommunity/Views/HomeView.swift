//
//  HomeView.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/12/26.
//

import SwiftUI

/// Colors from the home page Figma
enum HomeColor {
    static let background = Color.white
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
    @Environment(AuthManager.self) private var auth
    @State private var viewModel = HomeViewModel()
    @State private var showPairing = false
    @State private var showDeveloperTools = false
    /// Skips the first `onAppear` (the `.task` already loads then); reloads on later
    /// reappears, e.g. returning from a just-finished session.
    @State private var hasAppeared = false
    /// Pushes the tapped recent session's analysis feedback.
    @State private var selectedSession: Session? = nil
    @State private var showAllSessions = false
    @State private var profilePhoto: UIImage?
    /// Opens the Profile tab (set by MainTabView). Tapped from the avatar in the header.
    var onOpenProfile: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                statPills
                practiceBanner
                section("Quick start") { quickStart }
                section("Recent sessions") { recentSessions }
                section("Your progress") { progressCards }

                // ContentView: test screens and Sign out.
                Button {
                    showDeveloperTools = true
                } label: {
                    Label("Developer tools", systemImage: "wrench.and.screwdriver")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HomeColor.inactive)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: auth.userID) {
            if let userId = auth.userID {
                profilePhoto = ProfilePhotoStore.load(for: userId)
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
        .navigationDestination(isPresented: Binding(
            get: { selectedSession != nil },
            set: { if !$0 { selectedSession = nil } }
        )) {
            if let session = selectedSession, let userID = auth.userID {
                LiveSessionAnalysisView(session: session, userID: userID,
                                        onFinish: { selectedSession = nil })
            }
        }
        .navigationDestination(isPresented: $showAllSessions) {
            RecentSessionsView(userID: auth.userID ?? "")
        }
        .fullScreenCover(isPresented: $showPairing) { PairingSetupView() }
        .sheet(isPresented: $showDeveloperTools) { ContentView() }
    }

    // MARK: Header

    private var header: some View {
        let name = auth.currentUser?.username ?? "there"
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
            Button(action: onOpenProfile) {
                Group {
                    if let profilePhoto {
                        Image(uiImage: profilePhoto)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Text(name.prefix(1).uppercased())
                            .font(.headline)
                            .foregroundStyle(HomeColor.olive)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(hex: 0xE9F0DF))
                    }
                }
                .frame(width: 46, height: 46)
                .clipShape(Circle())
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

    private var statPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("🔥 \(auth.currentUser?.streak ?? 0) day streak", HomeColor.yellow)
                pill("⚡ \(viewModel.completedSessionCount) sessions", HomeColor.lavender)
            }
        }
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(HomeColor.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(color, in: Capsule())
    }

    // MARK: Banner

    private var practiceBanner: some View {
        Button { showPairing = true } label: {
            HStack(spacing: 16) {
                Tuxley(mood: .wave)
                    .frame(width: 80, height: 96)
                VStack(alignment: .leading, spacing: 8) {
                    Text("AI Interview Practice")
                        .font(.system(size: 18, weight: .bold))
                    Text("Focus on speaking and confidence")
                        .font(.system(size: 14, weight: .semibold))
                        .opacity(0.7)
                }
                .foregroundStyle(HomeColor.purple)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(HomeColor.lavender, in: RoundedRectangle(cornerRadius: 22))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.right")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(HomeColor.olive, in: Circle())
                    .padding(14)
            }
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
            Button { showPairing = true } label: {
                quickStartCard("AI Opponent", icon: "circle.grid.3x3.fill", tint: Color(hex: 0x9BAE63), fill: Color(hex: 0xEFF1DE))
            }
            Button { showPairing = true } label: {
                quickStartCard("Live Pairing", icon: "person.2", tint: Color(hex: 0x5B5FC0), fill: Color(hex: 0xEEF2FC))
            }
            NavigationLink {
                SpeakingProgressView(viewModel: SpeakingProgressViewModel(userId: auth.userID))
            } label: {
                quickStartCard("Deltas", icon: "chart.bar.fill", tint: Color(hex: 0x9A6BCB), fill: Color(hex: 0xF2EDF8))
            }
        }
        .buttonStyle(.plain)
    }

    private func quickStartCard(_ title: String, icon: String, tint: Color, fill: Color) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.headline)
                .frame(width: 36, height: 36)
                .background(.white, in: Circle())
            Text(title)
                .font(.system(size: 13))
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(fill, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
    }

    @ViewBuilder
    private var recentSessions: some View {
        if viewModel.recentSessions.isEmpty {
            Text("No sessions yet — start one above!")
                .font(.subheadline)
                .foregroundStyle(HomeColor.inactive)
                .homeCard()
        } else {
            VStack(spacing: 10) {
                ForEach(viewModel.recentSessions) { session in
                    Button {
                        selectedSession = session
                    } label: {
                        recentSessionRow(session)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showAllSessions = true
                } label: {
                    Text("See more")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HomeColor.purple)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(HomeColor.lavender.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HomeColor.border.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentSessionRow(_ session: Session) -> some View {
        HStack(spacing: 14) {
            // Per-user score (from main) so a debate shows the viewer's own scores.
            Tuxley(mood: TuxleyMood(score: session.averageScore(for: auth.userID) ?? 70))
                .padding(6)
                .frame(width: 44, height: 44)
                .background(HomeColor.background, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("\(session.mode.homeTitle) · \(session.dayText)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                Text(session.detailText(for: auth.userID))
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(HomeColor.text)
        }
        .homeCard()
    }

    // MARK: Progress

    private var progressCards: some View {
        let best = viewModel.strongestSkill
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(best?.name ?? "Top Skill")
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.purple)
                Text(best.map { "\($0.score)" } ?? "–")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(HomeColor.text)
                HomeProgressBar(score: best?.score ?? 0, color: HomeColor.olive)
            }
            .homeCard()

            VStack(alignment: .leading, spacing: 8) {
                Text("Skills")
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.purple)
                HStack(spacing: 6) {
                    ForEach(Array(viewModel.weakestSkills.enumerated()), id: \.offset) { index, skill in
                        VStack(spacing: 8) {
                            Text(skill.name)
                                .font(.caption)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(index == 0 ? HomeColor.purple : Color(hex: 0x5E7A3A))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(index == 0 ? Color(hex: 0xEDEBF8) : Color(hex: 0xE6EED8), in: Capsule())
                            HomeProgressBar(score: skill.score, color: HomeColor.yellow)
                        }
                    }
                }
            }
            .homeCard()
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    func homeCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.white, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
    }
}

private extension Session {
    /// Average of the 4 skill scores (0-100) for a participant. Resolves per user so a
    /// debate shows the viewer's own scores; nil when the session isn't scored for them.
    func averageScore(for userID: String?) -> Int? {
        guard let s = skillScore(for: userID) else { return nil }
        return (s.content.score + s.engagement.score + s.clarity.score + s.confidence.score) / 4
    }

    /// "Tech · 12 min · 3/5"
    func detailText(for userID: String?) -> String {
        [
            topic.map { "\($0)".capitalized },
            durationSeconds.map { "\(max(1, Int($0) / 60)) min" },
            averageScore(for: userID).map { "\(Int((Double($0) / 20).rounded()))/5" }
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}

#Preview {
    NavigationStack {
        HomeView()
    }
    .environment(AuthManager())
}
