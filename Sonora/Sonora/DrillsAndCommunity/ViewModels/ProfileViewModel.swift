//
//  ProfileViewModel.swift
//  Sonora
//
//  Created by Jocelyn Chen on 10/15/26.
//

//  ViewModel for the main Profile page.
//  ObservableObject to match HeatMapViewModel.

import Foundation
import Combine

@MainActor
final class ProfileViewModel: ObservableObject {

    // MARK: - State
    @Published private(set) var profile: UserProfile
    @Published private(set) var streak: Int
    @Published private(set) var errorMessage: String?
    @Published var friendCount = 0
    @Published var showAddFriend = false
    @Published private(set) var earnedIDs: Set<String> = []
    @Published private(set) var totalXP: Int = 0
    @Published private(set) var xpLevel: XPLevel = XPLevel(tier: 1, level: 1, xpIntoLevel: 0, xpForLevel: 1)

    // MARK: - Navigation state (the view binds to these)
    @Published var showEditProfile = false
    @Published var showProgress = false

    // MARK: - Hooks for pages that don't exist yet.
    // The buttons are real buttons; whoever presents this screen
    // assigns what they do.
    var onBack: (() -> Void)?                  // nil = no back button shown
    var onSettings: () -> Void = {}
    var onAddMode: () -> Void = {}

    @Published private var sessionScores: [SessionSkillScore] = []
    private let repository: any ProfileRepository

    init(
        profile: UserProfile,
        streak: Int,
        sessionScores: [SessionSkillScore]? = nil,
        repository: (any ProfileRepository)? = nil
    ) {
        self.profile = profile
        self.streak = streak
        if let sessionScores { self.sessionScores = sessionScores }
        self.repository = repository ?? MockProfileRepository(profile: profile)
        // The Profile tab is rebuilt (new view model) each time it's selected, so show
        // the last-loaded numbers immediately instead of placeholders that flicker to
        // the real values once `load()` returns.
        seedFromCache()
    }

    // MARK: - Cross-visit cache
    // A snapshot of the loaded numbers, kept per user so a freshly created view model
    // paints the correct values right away; `load()` then refreshes and re-caches.
    private struct Snapshot {
        var profile: UserProfile
        var streak: Int
        var streakTier: Int
        var totalXP: Int
        var xpLevel: XPLevel
        var completedSessions: Int?
        var completedDrills: Int?
        var speakingSeconds: Double?
        var earnedIDs: Set<String>
        var sessionScores: [SessionSkillScore]
    }
    private static var cache: [String: Snapshot] = [:]

    private func seedFromCache() {
        guard let snap = Self.cache[profile.id] else { return }
        profile = snap.profile
        streak = snap.streak
        streakTier = snap.streakTier
        totalXP = snap.totalXP
        xpLevel = snap.xpLevel
        completedSessions = snap.completedSessions
        completedDrills = snap.completedDrills
        speakingSeconds = snap.speakingSeconds
        earnedIDs = snap.earnedIDs
        sessionScores = snap.sessionScores
    }

    private func saveToCache() {
        Self.cache[profile.id] = Snapshot(
            profile: profile, streak: streak, streakTier: streakTier,
            totalXP: totalXP, xpLevel: xpLevel,
            completedSessions: completedSessions, completedDrills: completedDrills,
            speakingSeconds: speakingSeconds, earnedIDs: earnedIDs,
            sessionScores: sessionScores)
    }

    // MARK: - Display values
    var displayName: String { profile.fullName.isEmpty ? profile.username : profile.fullName }
    var handle: String { "@\(profile.username)" }
    var initials: String { profile.initials }
    
    /// Highest streak badge tier ever earned (5, 10, 15...), 0 for none.
    @Published private(set) var streakTier = 0

    var allBadges: [AchievementDefinition] {
        AchievementCatalog.all + AchievementCatalog.streakBadges(heldTier: streakTier)
    }
    /// Streak badges count as earned up to the highest tier ever reached
    /// (they're kept for good, even after the streak breaks).
    func isEarned(_ badge: AchievementDefinition) -> Bool {
        badge.category == .streak ? badge.target <= streakTier : earnedIDs.contains(badge.id)
    }

    /// When each drill/session badge was earned, keyed by badge ID.
    @Published private(set) var earnedDates: [String: Date] = [:]
    /// The saved streak badge: only the highest tier reached keeps its date.
    @Published private(set) var heldStreakTier = 0
    @Published private(set) var heldStreakEarnedAt: Date?

    /// When the badge was earned, if known. Lower streak tiers have no date of their own.
    func earnedDate(for badge: AchievementDefinition) -> Date? {
        guard isEarned(badge) else { return nil }
        if badge.category == .streak {
            return badge.target == heldStreakTier ? heldStreakEarnedAt : nil
        }
        return earnedDates[badge.id]
    }

    /// The user's current total for the badge's category, to show progress toward it.
    func progress(for badge: AchievementDefinition) -> Int {
        switch badge.category {
        case .drills: completedDrills ?? profile.totalDrills
        case .sessions: completedSessions ?? profile.totalSessions
        case .streak: streak
        case .weeklyWins: 0
        }
    }

    /// Completed sessions, counted from the same list Past sessions shows.
    /// Falls back to the stored profile total until it loads.
    @Published private(set) var completedSessions: Int?
    /// Completed drills from UserProgress (what drill completion updates).
    @Published private(set) var completedDrills: Int?

    var sessionsText: String { "\(completedSessions ?? profile.totalSessions)" }

    var levelText: String { "\((xpLevel.tier - 1) * 10 + xpLevel.level)" }
    var xpProgressText: String { "\(totalXP)" }

    var streakText: String { "\(streak) Day\(streak == 1 ? "" : "s")" }

    /// Seconds spoken in sessions and drills; nil until loaded.
    @Published private(set) var speakingSeconds: Double?
    var speakingTimeText: String {
        SpeakingTimeService.format(speakingSeconds ?? Double(profile.totalSpeakingSeconds))
    }

    var modes: [String] { profile.modes }

    // New in v2 design (requires UserProfile.pronouns and UserProfile.totalDrills)
    var pronouns: String { profile.pronouns }
    var bio: String { profile.bio }
    var drillsText: String { "\(completedDrills ?? profile.totalDrills)" }

    // MARK: - Recency-weighted skill averages
    // Linear weight: session at index i gets weight (i+1), so the most recent
    // session counts roughly twice as much as the oldest in a 10-session window.
    var skillAverages: [(name: String, score: Int)] {
        guard !sessionScores.isEmpty else { return [] }
        var wContent = 0.0, wClarity = 0.0, wConfidence = 0.0, wEngagement = 0.0
        var totalWeight = 0.0
        // Content is optional (0 = not scored, e.g. Apple Intelligence off), so it has
        // its own weight so unscored sessions don't drag the Content average down.
        var contentWeight = 0.0
        for (i, s) in sessionScores.enumerated() {
            let w = Double(i + 1)
            totalWeight += w
            if s.content.score > 0 {
                wContent += Double(s.content.score) * w
                contentWeight += w
            }
            wClarity += Double(s.clarity.score) * w
            wConfidence += Double(s.confidence.score) * w
            wEngagement += Double(s.engagement.score) * w
        }
        var averages: [(name: String, score: Int)] = []
        // Omit Content entirely when no session scored it, rather than showing a 0.
        if contentWeight > 0 {
            averages.append(("Content", Int((wContent / contentWeight).rounded())))
        }
        averages.append(("Clarity", Int((wClarity / totalWeight).rounded())))
        averages.append(("Confidence", Int((wConfidence / totalWeight).rounded())))
        averages.append(("Engagement", Int((wEngagement / totalWeight).rounded())))
        return averages
    }

    var overallScore: Int {
        let avgs = skillAverages
        guard !avgs.isEmpty else { return 0 }
        return avgs.map(\.score).reduce(0, +) / avgs.count
    }

    // MARK: - Loading
    func load() async {
        do {
            profile = try await repository.fetchProfile(userId: profile.id)
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't load your profile."
        }

        if let progress = try? await UserProgressService.fetch(for: profile.id) {
            totalXP = progress.lifetimeXP
        } else {
            totalXP = (try? await XPService.fetchXP(for: profile.id)) ?? 0
        }
        xpLevel = XPService.level(for: totalXP)

        // Re-read the streak too: it's passed in once, so a drill done since then
        // wouldn't show otherwise.
        if let latest = try? await UserService.getStreak(userID: profile.id) {
            streak = latest
        }

        // Streak badge: record a newly reached tier (catches up a missed sync),
        // then read the highest one earned.
        do {
            try await StreakAchievementService.syncStreakAchievement(userId: profile.id, streak: streak)
        } catch {
            print("Streak badge sync failed: \(error.localizedDescription)")
        }
        do {
            let held = try await StreakAchievementService.fetchStreakAchievement(userId: profile.id)
            let heldTier = held.flatMap(StreakAchievementService.streakAchievement(for:))?.target ?? 0
            heldStreakTier = heldTier
            heldStreakEarnedAt = held?.earnedAt
            streakTier = max(heldTier, StreakAchievementService.streakAchievement(for: streak)?.target ?? 0)
        } catch {
            // Couldn't read it: go by the streak itself.
            streakTier = StreakAchievementService.streakAchievement(for: streak)?.target ?? 0
        }

        // The same totals the badges are measured against, so a count shown here
        // always matches the badges earned (sessions = what Past sessions lists).
        async let speaking = try? SpeakingTimeService.totalSeconds(userId: profile.id)
        let totals = try? await AchievementService.totals(userId: profile.id)
        if let seconds = await speaking { speakingSeconds = seconds }
        if let totals {
            completedSessions = totals.sessions
            completedDrills = totals.drills
        }

        // Catch up on badges for milestones already reached (e.g. before badges
        // existed, or when the check after a session or drill failed).
        if let totals {
            do {
                try await AchievementService.evaluate(userId: profile.id, totals: totals)
            } catch {
                print("Badge check failed: \(error.localizedDescription)")
            }
        }
        let earned = (try? await AchievementService.fetchEarned(userId: profile.id)) ?? []
        earnedIDs = Set(earned.map(\.achievementId))
        earnedDates = Dictionary(earned.map { ($0.achievementId, $0.earnedAt) }, uniquingKeysWith: min)

        if let scores = try? await SessionScoreHistoryStore().history(forUserID: profile.id),
           !scores.isEmpty {
            sessionScores = scores
        }

        // Remember this load so the next visit to the tab shows these numbers instantly.
        saveToCache()
    }

    // MARK: - Actions
    func editProfileTapped() { showEditProfile = true }
    func viewProgressTapped() { showProgress = true }
    func settingsTapped() { onSettings() }
    func addModeTapped() { onAddMode() }

    // MARK: - Child ViewModels
    func makeEditViewModel() -> EditProfileViewModel {
        EditProfileViewModel(profile: profile, repository: repository) { [weak self] updated in
            self?.profile = updated
            self?.showEditProfile = false
        }
    }

    func makeProgressViewModel() -> SpeakingProgressViewModel {
        SpeakingProgressViewModel(userId: profile.id)
    }
}

extension ProfileViewModel {
    // MARK: - Friends
    var friendsText: String { "\(friendCount)" }

    func addFriendTapped() { showAddFriend = true }

    func loadFriendCount() async {
        // Skip in Xcode previews, where Firebase isn't configured.
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        do {
            friendCount = try await FriendshipService().fetchFriends().count
        } catch {
            print("Couldn't load friend count: \(error)")
        }
    }
}
