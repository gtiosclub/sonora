//
//  StreakAchievementService.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/16/26.
//

import FirebaseFirestore

struct StreakBadge {
    let id: String
    let name: String
    let emoji: String
    let artworkName: String
    let target: Int
}

enum StreakAchievementService {
    /// Streak tiers every 5 days: 5, 10, 15, ...
    static let streakTierSize = 5

    /// The highest streak badge a user has ever earned, stored at Users/{uid}/EarnedAchievements/streak.
    /// Streak badges are permanent: every tier up to this one counts as earned, even after the streak breaks.
    private static func streakBadgeRef(userId: String) -> DocumentReference {
        Firestore.firestore()
            .collection("Users").document(userId)
            .collection("EarnedAchievements").document("streak")
    }

    /// The badge for the highest tier this streak has reached, or nil under 5 days
    static func streakAchievement(for streak: Int) -> StreakBadge? {
        let tier = streak / streakTierSize * streakTierSize
        guard tier > 0 else { return nil }
        return StreakBadge(
            id: "streak-\(tier)",
            name: "\(tier)-day streak",
            emoji: AchievementCatalog.streakEmoji(days: tier),
            artworkName: "",
            target: tier
        )
    }

    /// The definition for a saved streak badge ("streak-10" -> 10-day streak)
    static func streakAchievement(for earned: EarnedAchievement) -> StreakBadge? {
        Int(earned.achievementId.replacingOccurrences(of: "streak-", with: "")).flatMap(streakAchievement(for:))
    }

    /// Records a newly reached streak tier in Firebase. Badges are kept forever:
    /// higher tier -> replace, same or lower tier (or a broken streak) -> keep what's saved.
    static func syncStreakAchievement(userId: String, streak: Int) async throws {
        guard let badge = streakAchievement(for: streak) else { return }

        let ref = streakBadgeRef(userId: userId)
        let current = try? await ref.getDocument().data(as: EarnedAchievement.self)
        let currentTier = current.flatMap(streakAchievement(for:))?.target ?? 0
        guard badge.target > currentTier else { return }

        let earned = EarnedAchievement(userId: userId, achievementId: badge.id, earnedAt: Date())
        try ref.setData(from: earned)
    }

    /// The user's highest earned streak badge, or nil if they don't have one
    static func fetchStreakAchievement(userId: String) async throws -> EarnedAchievement? {
        let snapshot = try await streakBadgeRef(userId: userId).getDocument()
        guard snapshot.exists else { return nil }
        return try snapshot.data(as: EarnedAchievement.self)
    }
}
