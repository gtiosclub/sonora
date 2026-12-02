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
    @Environment(AuthManager.self) private var auth
    @State private var viewModel = HomeViewModel()
    /// Which partner the setup screen opens with ("AI partner" / "Live person"); nil hides it.
    @State private var pairingPartner: String?
    /// Skips the first `onAppear` (the `.task` already loads then); reloads on later
    /// reappears, e.g. returning from a just-finished session.
    @State private var hasAppeared = false
    /// Opens the Profile tab (set by MainTabView). Tapped from the avatar in the header.
    var onOpenProfile: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                statPills
                practiceBanner
                section("Quick start") { quickStart }
                section("Your progress") { progressCards }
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
        .fullScreenCover(isPresented: Binding(
            get: { pairingPartner != nil },
            set: { if !$0 { pairingPartner = nil } }
        )) {
            PairingSetupView(initialPartner: pairingPartner ?? "Live person")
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

    private var statPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("🔥 \(auth.currentUser?.streak ?? 0) day streak", HomeColor.yellow)
                pill("⚡ \(viewModel.completedSessionCount) sessions", HomeColor.lavender)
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
                Tuxley(mood: .wave)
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
            Button { pairingPartner = "AI partner" } label: {
                quickStartCard("AI Opponent", icon: "circle.grid.3x3.fill", tint: Color(hex: 0x9BAE63), fill: Color(hex: 0xEFF1DE))
            }
            Button { pairingPartner = "Live person" } label: {
                quickStartCard("Live Pairing", icon: "person.2", tint: Color(hex: 0x5B5FC0), fill: Color(hex: 0xEEF2FC))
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
        .glassCard(cornerRadius: 18, tint: fill, interactive: true)
    }

    // MARK: Progress

    @ViewBuilder
    private var progressCards: some View {
        if let best = viewModel.strongestSkill {
            skillCards(best: best)
        } else {
            Text("Finish a session to see your skill scores here.")
                .font(.subheadline)
                .foregroundStyle(HomeColor.inactive)
                .homeCard()
        }
    }

    /// Scores from the latest scored session (same as the Progress tab).
    private func skillCards(best: (name: String, score: Int)) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(best.name)
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.purple)
                Text("\(best.score)")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(HomeColor.text)
                HomeProgressBar(score: best.score, color: HomeColor.olive)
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
            .glassCard(cornerRadius: 18)
    }
}

#Preview {
    NavigationStack {
        HomeView()
    }
    .environment(AuthManager())
}

