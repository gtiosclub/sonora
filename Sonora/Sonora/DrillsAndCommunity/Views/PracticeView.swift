//
//  PracticeView.swift
//  Sonora
//

import SwiftUI

/// Practice Drills (opened from Home / Quick Start): today's drill, then the four skills
/// to browse. `PracticeView(focusSkill:)` is one skill's page: the user's sessions whose
/// weakest skill it is (a personalized drill is written for each) and the skill's quick drills.
struct PracticeView: View {
    /// nil = the main Practice Drills page; set = that skill's page.
    var focusSkill: DrillSkill? = nil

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

    /// When false, hides the back button (used when PracticeView is the tab root).
    var showBackButton = true

    @Environment(AuthManager.self) private var auth

    /// Recent completed sessions in every mode, newest first, with this user's scores.
    @State private var sessions: [Session] = []
    @State private var weakestSkill: DrillSkill?
    /// Two picks, drawn again each time the page loads (see `pickRecommended`).
    @State private var recommended: [Item] = []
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

    /// Sessions whose weakest skill is `skill`, as library items.
    private func sessionItems(for skill: DrillSkill) -> [Item] {
        sessions(for: skill).map(Item.session)
    }

    /// The skill's quick drills (no session needed).
    private func quickItems(for skill: DrillSkill) -> [Item] {
        DrillCatalog.standaloneDrills(for: skill).map(Item.solo)
    }

    /// The single recommended drill shown at the top.
    private var todaysDrill: Item? { recommended.first }

    // MARK: Demo mode
    // DEMO: Today's drill is always the most recent interview, drilled on confidence,
    // titled `demoTitle`. Set to false to go back to the normal picks.
    private static let demoTodaysDrill = true
    private static let demoSkill: DrillSkill = .confidence
    private static let demoTitle = "Interview Introduction Practice"

    /// True for the Today's drill card's session while demo mode is on.
    private func isDemoPick(_ item: Item) -> Bool {
        guard Self.demoTodaysDrill, case .session(let session) = item else { return false }
        return session.id == todaysDrill.flatMap { if case .session(let s) = $0 { s.id } else { nil } }
    }

    /// The skill shown for a drill; `demoSkill` for the demo pick.
    private func shownSkill(of item: Item) -> DrillSkill? {
        isDemoPick(item) ? Self.demoSkill : item.skill
    }

    var body: some View {
        let _ = titlesVersion
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let focusSkill {
                    skillPage(focusSkill)
                } else {
                    hub
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        // Reloads each time the page appears, and after a drill is completed (it
        // moves lastDrillDate), so Today's drill and the sessions stay current.
        .task(id: auth.currentUser?.lastDrillDate) { await load() }
        .navigationDestination(isPresented: $showDestination) { destinationView }
    }

    // MARK: Main page

    @ViewBuilder
    private var hub: some View {
        header

        if let todaysDrill {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Today's Drill")
                todayCard(todaysDrill)
            }
        }

        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Browse By Skill")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(DrillSkill.allCases) { skill in
                    NavigationLink {
                        PracticeView(focusSkill: skill)
                    } label: {
                        skillTile(skill)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func skillTile(_ skill: DrillSkill) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: Self.icon(for: skill))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HomeColor.purple)
                    .frame(width: 36, height: 36)
                    .background(Color(hex: 0xEDEBF8), in: Circle())
                Spacer(minLength: 4)
                if skill == weakestSkill {
                    Text("Your Focus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(HomeColor.text)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(HomeColor.yellow, in: Capsule())
                }
            }
            Text(skill.rawValue)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(HomeColor.purple)
            Text(Self.tagline(for: skill))
                .font(.caption)
                .foregroundStyle(HomeColor.inactive)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 18, interactive: true)
    }

    /// One short line for a tile; the skill page shows the full `blurb`.
    static func tagline(for skill: DrillSkill) -> String {
        switch skill {
        case .content: "Make strong points"
        case .clarity: "Speak clearly"
        case .confidence: "Sound sure of yourself"
        case .engagement: "Keep them hooked"
        }
    }

    static func icon(for skill: DrillSkill) -> String {
        switch skill {
        case .content: "text.bubble"
        case .clarity: "waveform"
        case .confidence: "figure.stand"
        case .engagement: "sparkles"
        }
    }

    // MARK: Skill page

    @ViewBuilder
    private func skillPage(_ skill: DrillSkill) -> some View {
        DrillTopBar(title: skill.rawValue)

        Text(skill.blurb)
            .font(.system(size: 15))
            .foregroundStyle(HomeColor.inactive)

        let personalized = sessionItems(for: skill)
        if !personalized.isEmpty {
            listGroup("Personalized For You", personalized)
        }
        listGroup("Quick Drills", quickItems(for: skill))
    }

    // MARK: Header and daily goal

    /// Title centered on the page; back button on the left, streak and goal on the right.
    private var header: some View {
        ZStack {
            Text("Practice Drills")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(HomeColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 84)
            HStack(spacing: 8) {
                if showBackButton {
                    BackButton()
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    Image(systemName: "flame")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HomeColor.orange)
                    Text("\(streak)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(HomeColor.text)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(streak)-day streak")
                goalMark
            }
        }
    }

    /// Daily goal: a green check once today's drill is done, an empty dashed circle before.
    private var goalMark: some View {
        Image(systemName: drilledToday ? "checkmark.circle.fill" : "circle.dashed")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(drilledToday ? HomeColor.olive : HomeColor.inactive)
            .accessibilityLabel(drilledToday ? "Daily goal done" : "Daily goal not done yet")
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 19, weight: .bold))
            .foregroundStyle(HomeColor.text)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var goal: Int { StreakService.dailyGoalDrills }

    // MARK: Drills

    private func title(of item: Item) -> String {
        if isDemoPick(item) { return Self.demoTitle }
        return switch item {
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

    /// Why this drill is suggested, in plain words.
    private func reason(for item: Item) -> String {
        switch item {
        case .session(let session):
            guard let skill = shownSkill(of: item) else { return "Written from your last \(session.mode.title.lowercased())" }
            return "Your \(skill.rawValue.lowercased()) was lowest in this \(session.mode.title.lowercased())"
        case .solo:
            if let skill = item.skill, skill == weakestSkill {
                return "Builds \(skill.rawValue.lowercased()), your lowest skill"
            }
            return "A good drill to start with"
        }
    }

    /// One full-width card: what the drill is, why, how long, and a Start button.
    private func todayCard(_ item: Item) -> some View {
        let isSession: Bool = { if case .session = item { return true }; return false }()
        let detail = (["2 min", modeTitle(of: item)] + [shownSkill(of: item)?.rawValue].compactMap { $0 }).joined(separator: " · ")
        return Button {
            Task { await open(item) }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(isSession ? "Personalized For You" : "Quick Drill",
                              systemImage: isSession ? "sparkles" : "bolt")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(HomeColor.purple.opacity(0.75))
                        Text(title(of: item))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(HomeColor.purple)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text(detail)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(HomeColor.purple.opacity(0.8))
                    }
                    Spacer(minLength: 8)
                    Group {
                        if generatingID == item.id {
                            ProgressView().tint(.white)
                        } else {
                            Text("Start")
                                .font(.system(size: 15, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 40)
                    .background(HomeColor.purple, in: Capsule())
                }
                Label(reason(for: item), systemImage: "lightbulb")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(HomeColor.text.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 20, tint: HomeColor.lavender, interactive: true)
        }
        .buttonStyle(.plain)
        .disabled(generatingID != nil)
    }

    /// A titled card of drill rows.
    private func listGroup(_ title: String, _ items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(HomeColor.text)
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
                drillText: prompt.drillContext,
                topicOverride: isDemoPick(.session(session)) ? Self.demoTitle : nil,
                weakSkillOverride: isDemoPick(.session(session)) ? Self.demoSkill.rawValue : nil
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
            // Demo pick: rule out every drill that doesn't work on `demoSkill`.
            let excluding: Set<String> = isDemoPick(item)
                ? Set(session.mode.drillOptions.filter { DrillCatalog.skill(of: $0) != Self.demoSkill }.map(\.rawValue))
                : []
            let prompt = await DrillGenerator.generate(
                for: session,
                writer: isDemoPick(item) ? OpenAIDrillContextWriter(focusSkill: Self.demoSkill) : nil,
                excluding: excluding
            )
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
        if Self.demoTodaysDrill, let latestInterview = sessions.first(where: { $0.mode == .interview }) {
            recommended = [.session(latestInterview)]
        }
        // Demo: "Your Focus" sits on the demo skill too.
        if Self.demoTodaysDrill { weakestSkill = Self.demoSkill }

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
