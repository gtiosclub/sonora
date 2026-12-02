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

        var mode: Session.Mode {
            switch self {
            case .session(let session): session.mode
            case .solo(let starter): starter.mode
            }
        }

        /// The skill it works on: a session's weakest skill, or the drill's skill.
        var skill: DrillSkill? {
            switch self {
            case .session(let session): session.sessionSkillScore?.weakest.flatMap { DrillSkill(rawValue: $0.name) }
            case .solo(let starter): DrillCatalog.skill(of: starter.drill)
            }
        }
    }

    @Environment(AuthManager.self) private var auth

    /// Recent completed sessions in every mode, newest first, with this user's scores.
    @State private var sessions: [Session] = []
    @State private var weakestSkill: DrillSkill?
    /// Two picks, drawn again each time the page loads (see `pickRecommended`).
    @State private var recommended: [Item] = []
    /// The skill listed under Explore drills. Starts on the weakest skill.
    @State private var selectedSkill: DrillSkill?
    @State private var generatingID: String?
    @State private var destination: Destination?
    @State private var showDestination = false
    /// Bumped when AI session titles arrive, so rows re-read `displayPrompt`.
    @State private var titlesVersion = 0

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

    private var exploreSkill: DrillSkill { selectedSkill ?? weakestSkill ?? .content }

    /// The 2 most recent sessions whose weakest skill is the selected one.
    private var exploreSessions: [Item] {
        Array(sessions(for: exploreSkill).prefix(2)).map(Item.session)
    }

    /// The selected skill's solo drills.
    private var exploreSolo: [Item] {
        DrillCatalog.standaloneDrills(for: exploreSkill).map(Item.solo)
    }

    var body: some View {
        let _ = titlesVersion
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
                    Text(exploreSkill.blurb)
                        .font(.footnote)
                        .foregroundStyle(HomeColor.inactive)
                    exploreGroups
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        // Reloads each time the page appears, and after a drill is completed (it
        // moves lastDrillDate), so Recommended and the sessions stay current.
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

    private var goal: Int { StreakService.dailyGoalDrills }

    private var dailyGoalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Daily goal · \(drilledToday ? 1 : 0) of \(goal) drill\(goal == 1 ? "" : "s")")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(HomeColor.text)
            HomeProgressBar(score: drilledToday ? 100 / goal : 0, color: HomeColor.olive)
            Text(dailyGoalMessage)
                .font(.caption)
                .foregroundStyle(HomeColor.text.opacity(0.8))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 18, tint: HomeColor.yellow)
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
        case .session(let session): "\(session.mode.title) · \(session.detailLine)"
        case .solo(let starter): starter.mode.title
        }
    }

    private func modeTitle(of item: Item) -> String {
        switch item {
        case .session(let session): session.mode.title
        case .solo(let starter): starter.mode.title
        }
    }

    private func icon(of item: Item) -> String {
        switch item {
        case .session(let session): session.mode.icon
        case .solo(let starter): starter.drill.icon
        }
    }

    private func recommendedCard(_ item: Item) -> some View {
        let isSession: Bool = { if case .session = item { return true }; return false }()
        return Button {
            Task { await open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label(isSession ? "From your session" : "Practice drill",
                      systemImage: isSession ? "sparkles" : "target")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HomeColor.purple.opacity(0.75))
                Text(title(of: item))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                Text([modeTitle(of: item), item.skill?.rawValue].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HomeColor.purple.opacity(0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if generatingID == item.id {
                    ProgressView().tint(HomeColor.purple)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .glassCard(cornerRadius: 16, tint: HomeColor.lavender, interactive: true)
        }
        .buttonStyle(.plain)
        .disabled(generatingID != nil)
    }

    /// The selected skill's drills, in two labeled groups.
    private var exploreGroups: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !exploreSessions.isEmpty {
                exploreGroup("From your sessions", exploreSessions)
            }
            exploreGroup("Practice drills", exploreSolo)
        }
    }

    private func exploreGroup(_ title: String, _ items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(HomeColor.inactive)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Divider().padding(.leading, 58)
                    }
                    drillRow(item)
                }
            }
            .glassCard(cornerRadius: 14)
        }
    }

    private func drillRow(_ item: Item) -> some View {
        Button {
            Task { await open(item) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon(of: item))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HomeColor.purple)
                    .frame(width: 32, height: 32)
                    .background(Color(hex: 0xEDEBF8), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(of: item))
                        .font(.system(size: 15, weight: .semibold))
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

        // One read of the session history for every mode.
        if let loaded = try? await DrillSessionStore.recentSessions(userId: userId) {
            sessions = loaded
        }

        // Weakest skills from the latest scored session (what Home and Progress show),
        // else the stored skill profile.
        var ranked = DrillSkill.allCases
        if let latest = sessions.lazy.compactMap(\.sessionSkillScore).first {
            ranked = DrillSkill.ranked(in: latest)
            weakestSkill = ranked.first
        } else if let profile = try? await SkillProfileService.fetch(for: userId) {
            ranked = DrillSkill.ranked(in: profile)
            weakestSkill = ranked.first
        }

        let pastDrills = (try? await DrillCompletionService.completedDrills(userId: userId)) ?? []
        recommended = pickRecommended(focus: Array(ranked.prefix(2)), pastDrills: pastDrills)

        // Title untitled sessions with AI (cached), then refresh the rows.
        if await SessionTitles.generateMissing(for: sessions) { titlesVersion += 1 }
    }

    /// Two drills for the user's two weakest skills, picked at random so the list
    /// changes between visits. Leaves out drills done in the last few days and
    /// sessions already drilled on, and makes the two picks differ in skill or mode
    /// when it can.
    private func pickRecommended(focus: [DrillSkill], pastDrills: [Drill]) -> [Item] {
        let cutoff = Date().addingTimeInterval(-3 * 24 * 3600)
        let recent = pastDrills.filter { $0.date >= cutoff }
        let doneDrills = Set(recent.compactMap { drill in
            (drill.drillKind ?? drill.taskType?.rawValue).map { DrillCatalog.id(mode: drill.mode, kind: $0) }
        })
        let drilledSessions = Set(recent.compactMap { $0.sourceSession?.id })

        // The 3 most recent sessions per skill, plus the skill's solo drills.
        let all: [Item] = focus.flatMap { skill in
            sessions(for: skill).prefix(3).map(Item.session)
                + DrillCatalog.standaloneDrills(for: skill).map(Item.solo)
        }
        let fresh = all.filter { item in
            switch item {
            case .session(let session): !drilledSessions.contains(session.id)
            case .solo(let starter): !doneDrills.contains(DrillCatalog.id(mode: starter.mode, kind: starter.drill.rawValue))
            }
        }
        // Everything done lately: fall back to the full list rather than show nothing.
        let pool = fresh.count >= 2 ? fresh : all

        guard let first = pool.randomElement() else { return [] }
        let rest = pool.filter { $0.id != first.id }
        let varied = rest.filter { $0.skill != first.skill || $0.mode != first.mode }
        guard let second = (varied.isEmpty ? rest : varied).randomElement() else { return [first] }
        return [first, second]
    }
}

#Preview {
    NavigationStack {
        PracticeView()
    }
    .environment(AuthManager())
}
