//
//  PracticeView.swift
//  Sonora
//

import SwiftUI

/// Practice Drills (opened from Quick Start), laid out like the Figma drill library:
/// header with streak, daily goal, skill chips, Recommended for you, Explore drills.
/// Drills are grouped by the four skills sessions are scored on. Each skill lists the
/// user's analyzed sessions whose weakest skill it is (tapping one generates a drill for
/// that session, as before) and the skill's solo drills.
struct PracticeView: View {
    private enum Destination {
        /// A drill was picked: choose which session to base it on first.
        case chooseSession(StarterDrill, alternatives: [StarterDrill])
        case generated(Session, DrillPrompt)
    }

    /// A drill the library can open: a past session, or a solo drill.
    private enum Item: Identifiable {
        case session(Session)
        case solo(StarterDrill)

        var id: String {
            switch self {
            case .session(let session): "session-\(session.id)"
            case .solo(let starter): "solo-\(starter.id)"
            }
        }
    }

    @Environment(AuthManager.self) private var auth

    /// Recent analyzed sessions in every mode, newest first.
    @State private var sessions: [Session] = []
    @State private var weakestSkill: DrillSkill?
    /// The skill listed under Explore drills. Starts on the weakest skill.
    @State private var selectedSkill: DrillSkill?
    @State private var generatingID: String?
    @State private var destination: Destination?
    @State private var showDestination = false

    private var streak: Int { auth.currentUser?.streak ?? 0 }

    /// One drill a day keeps the streak going.
    private var drilledToday: Bool {
        guard let last = auth.currentUser?.lastDrillDate else { return false }
        return User.daysBetween(last, Date()) == 0
    }

    /// Sessions whose weakest skill is `skill`: the generated drill targets the weakest skill.
    private func sessions(for skill: DrillSkill) -> [Session] {
        sessions.filter { session in
            session.sessionSkillScore?.weakest.flatMap { DrillSkill(rawValue: $0.name) } == skill
        }
    }

    private func items(for skill: DrillSkill) -> [Item] {
        sessions(for: skill).map(Item.session) + DrillCatalog.standaloneDrills(for: skill).map(Item.solo)
    }

    private var exploreSkill: DrillSkill { selectedSkill ?? weakestSkill ?? .content }

    /// The selected skill's list: the 2 most recent matching sessions, then its solo drills.
    private var exploreItems: [Item] {
        Array(sessions(for: exploreSkill).prefix(2)).map(Item.session)
            + DrillCatalog.standaloneDrills(for: exploreSkill).map(Item.solo)
    }

    /// Two picks for the weakest skill: sessions first, then solo drills.
    private var recommended: [Item] {
        Array(items(for: weakestSkill ?? .content).prefix(2))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                dailyGoalCard

                if !recommended.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recommended for you")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(HomeColor.text)
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(recommended) { item in
                                recommendedCard(item)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Explore drills")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    skillChips
                    exploreList
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        // Reloads after a drill is completed (it moves lastDrillDate).
        .task(id: auth.currentUser?.lastDrillDate) { await load() }
        .navigationDestination(isPresented: $showDestination) { destinationView }
    }

    // MARK: Header and daily goal

    private var header: some View {
        HStack(spacing: 10) {
            BackButton()
            Tuxley(mood: .wave)
                .frame(width: 30, height: 36)
            Text("Practice Drills")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(HomeColor.text)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                Image(systemName: "flame")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HomeColor.orange)
                Text("\(streak)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(HomeColor.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(streak)-day streak")
        }
    }

    private var dailyGoalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Daily goal · \(drilledToday ? 1 : 0) of 1 drill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(HomeColor.text)
            HomeProgressBar(score: drilledToday ? 100 : 0, color: HomeColor.olive)
            Text(dailyGoalMessage)
                .font(.caption)
                .foregroundStyle(HomeColor.text.opacity(0.8))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.yellow, in: RoundedRectangle(cornerRadius: 18))
    }

    private var dailyGoalMessage: String {
        if drilledToday { return "Done for today. Your streak is safe!" }
        return "One drill today keeps your streak going."
    }

    /// Picks which skill's drills are listed under Explore drills.
    private var skillChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DrillSkill.allCases) { skill in
                    let isOn = skill == exploreSkill
                    Button {
                        selectedSkill = skill
                    } label: {
                        Text(skill.rawValue)
                            .font(.system(size: 14, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? .white : HomeColor.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(isOn ? HomeColor.purple : .white, in: Capsule())
                            .overlay(Capsule().stroke(isOn ? HomeColor.purple : HomeColor.border))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Drills

    private func title(of item: Item) -> String {
        switch item {
        case .session(let session): session.displayPrompt
        case .solo(let starter): starter.drill.title
        }
    }

    private func subtitle(of item: Item) -> String {
        switch item {
        case .session(let session): "From your \(session.mode.title.lowercased()) · \(session.detailLine)"
        case .solo(let starter): starter.mode.title
        }
    }

    private func modeTitle(of item: Item) -> String {
        switch item {
        case .session(let session): session.mode.title
        case .solo(let starter): starter.mode.title
        }
    }

    private func recommendedCard(_ item: Item) -> some View {
        Button {
            Task { await open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Text(title(of: item))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                DrillPill(text: modeTitle(of: item), color: .white)
                Spacer(minLength: 0)
                if generatingID == item.id {
                    ProgressView().tint(HomeColor.purple)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .background(HomeColor.lavender, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(generatingID != nil)
    }

    /// The selected skill's drills as rows inside one card.
    private var exploreList: some View {
        VStack(spacing: 0) {
            ForEach(Array(exploreItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider().padding(.leading, 14)
                }
                drillRow(item)
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(HomeColor.border.opacity(0.7)))
    }

    private func drillRow(_ item: Item) -> some View {
        Button {
            Task { await open(item) }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(of: item))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(HomeColor.text)
                        .lineLimit(1)
                    Text(subtitle(of: item))
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if generatingID == item.id {
                    ProgressView().tint(HomeColor.purple)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(HomeColor.inactive)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(generatingID != nil)
    }

    // MARK: Opening a drill

    @ViewBuilder
    private var destinationView: some View {
        switch destination {
        case .chooseSession(let starter, let alternatives):
            DrillSessionPickerView(
                starter: starter,
                alternatives: alternatives,
                sessions: sessions.filter { $0.mode == starter.mode }
            )
        case .generated(let session, let prompt):
            DrillDetailView(
                session: session,
                responseMode: .audio,
                drill: prompt.drill,
                drillText: prompt.drillContext
            )
        case nil:
            EmptyView()
        }
    }

    private func open(_ item: Item) async {
        switch item {
        case .solo(let starter):
            let skill = DrillCatalog.skill(of: starter.drill)
            destination = .chooseSession(starter, alternatives: DrillCatalog.standaloneDrills(for: skill))
            showDestination = true
        case .session(let session):
            // Same as the per-mode drill page: the generator picks the drill for this session.
            generatingID = item.id
            defer { generatingID = nil }
            let prompt = await DrillGenerator.generate(for: session)
            destination = .generated(session, prompt)
            showDestination = true
        }
    }

    // MARK: Loading

    private func load() async {
        guard let userId = auth.userID else { return }

        var loaded: [Session] = []
        for mode in DrillCatalog.modes {
            if let recent = try? await DrillSessionStore.recentAnalyzedSessions(userId: userId, mode: mode) {
                loaded += recent
            }
        }
        sessions = loaded.sorted { ($0.startTime ?? $0.createdAt) > ($1.startTime ?? $1.createdAt) }

        if let profile = try? await SkillProfileService.fetch(for: userId) {
            weakestSkill = DrillSkill.weakest(in: profile)
        }
    }
}

#Preview {
    NavigationStack {
        PracticeView()
    }
    .environment(AuthManager())
}
