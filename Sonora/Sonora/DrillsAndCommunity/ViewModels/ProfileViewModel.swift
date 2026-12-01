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
    var onAddMasteredTopic: () -> Void = {}
    var onAddChallengingTopic: () -> Void = {}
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
    }

    // MARK: - Display values
    var displayName: String { profile.fullName.isEmpty ? profile.username : profile.fullName }
    var handle: String { "@\(profile.username)" }
    var initials: String { profile.initials }
    
    /// Highest streak badge tier held (5, 10, 15...), 0 for none.
    @Published private(set) var streakTier = 0

    var allBadges: [AchievementDefinition] {
        AchievementCatalog.all + AchievementCatalog.streakBadges(heldTier: streakTier)
    }
    /// Streak badges count as earned up to the tier the current streak reached
    /// (one is held at a time, and it goes when the streak breaks).
    func isEarned(_ badge: AchievementDefinition) -> Bool {
        badge.category == .streak ? badge.target <= streakTier : earnedIDs.contains(badge.id)
    }

    /// Completed sessions, counted from the same list Past sessions shows.
    /// Falls back to the stored profile total until it loads.
    @Published private(set) var completedSessions: Int?
    /// Completed drills from UserProgress (what drill completion updates).
    @Published private(set) var completedDrills: Int?

    var sessionsText: String { "\(completedSessions ?? profile.totalSessions)" }

    var levelText: String { "\((xpLevel.tier - 1) * 10 + xpLevel.level)" }
    var xpProgressText: String { "\(xpLevel.xpIntoLevel)/\(xpLevel.xpForLevel)" }

    var streakText: String { "\(streak) day\(streak == 1 ? "" : "s")" }

    var masteredTopics: [String] { profile.masteredTopics }
    var challengingTopics: [String] { profile.challengingTopics }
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
        for (i, s) in sessionScores.enumerated() {
            let w = Double(i + 1)
            totalWeight += w
            wContent += Double(s.content.score) * w
            wClarity += Double(s.clarity.score) * w
            wConfidence += Double(s.confidence.score) * w
            wEngagement += Double(s.engagement.score) * w
        }
        return [
            ("Content", Int((wContent / totalWeight).rounded())),
            ("Clarity", Int((wClarity / totalWeight).rounded())),
            ("Confidence", Int((wConfidence / totalWeight).rounded())),
            ("Engagement", Int((wEngagement / totalWeight).rounded()))
        ]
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

        // Streak badge: bring it in line with the streak (catches up a missed sync),
        // then read the one held.
        do {
            try await StreakAchievementService.syncStreakAchievement(userId: profile.id, streak: streak)
        } catch {
            print("Streak badge sync failed: \(error.localizedDescription)")
        }
        do {
            let held = try await StreakAchievementService.fetchStreakAchievement(userId: profile.id)
            streakTier = held.flatMap(StreakAchievementService.streakAchievement(for:))?.target ?? 0
        } catch {
            // Couldn't read it: go by the streak itself.
            streakTier = StreakAchievementService.streakAchievement(for: streak)?.target ?? 0
        }

        // The same totals the badges are measured against, so a count shown here
        // always matches the badges earned (sessions = what Past sessions lists).
        let totals = try? await AchievementService.totals(userId: profile.id)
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

        if let scores = try? await SessionScoreHistoryStore().history(forUserID: profile.id),
           !scores.isEmpty {
            sessionScores = scores
        }
    }

    // MARK: - Actions
    func editProfileTapped() { showEditProfile = true }
    func viewProgressTapped() { showProgress = true }
    func settingsTapped() { onSettings() }
    func addMasteredTopicTapped() { onAddMasteredTopic() }
    func addChallengingTopicTapped() { onAddChallengingTopic() }
    func addModeTapped() { onAddMode() }

    // MARK: - Topics

    enum TopicList { case mastered, challenging }

    /// Adds a topic (ignored if it's empty or already listed, ignoring case) and saves.
    func addTopic(_ topic: String, to list: TopicList) async {
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topic.isEmpty else { return }
        var updated = profile
        switch list {
        case .mastered:
            guard !updated.masteredTopics.contains(where: { $0.caseInsensitiveCompare(topic) == .orderedSame })
            else { return }
            updated.masteredTopics.append(topic)
        case .challenging:
            guard !updated.challengingTopics.contains(where: { $0.caseInsensitiveCompare(topic) == .orderedSame })
            else { return }
            updated.challengingTopics.append(topic)
        }
        await saveTopics(updated)
    }

    func removeTopic(_ topic: String, from list: TopicList) async {
        var updated = profile
        switch list {
        case .mastered: updated.masteredTopics.removeAll { $0 == topic }
        case .challenging: updated.challengingTopics.removeAll { $0 == topic }
        }
        await saveTopics(updated)
    }

    /// Shows the change straight away, then saves; undone if saving fails.
    private func saveTopics(_ updated: UserProfile) async {
        let previous = profile
        profile = updated
        do {
            try await repository.saveProfile(updated)
            errorMessage = nil
        } catch {
            profile = previous
            errorMessage = "Couldn't save your topics. Try again."
        }
    }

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
