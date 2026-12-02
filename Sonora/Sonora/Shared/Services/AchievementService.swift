//
//  AchievementService.swift
//  Sonora
//
//  Created by Sean Kim on 11/16/26.
//

import FirebaseFirestore

enum AchievementService {
    private static func earnedRef(_ userId: String) -> CollectionReference {
        Firestore.firestore().collection("UserProgress").document(userId)
            .collection("earnedAchievements")
    }

    /// The totals badges are measured against. Sessions are counted from the user's
    /// history (what Past sessions and the profile show), not the UserProgress
    /// counter, which only counts sessions analyzed since counting was added. Drills
    /// use the larger of the counter and the saved drills, for the same reason.
    struct Totals: Equatable {
        var sessions: Int
        var drills: Int
        var weeklyWins: Int
    }

    static func totals(userId: String) async throws -> Totals {
        let progress = try await UserProgressService.fetch(for: userId)
        let sessions = (try? await SessionHistoryService.completedSessionCount(userID: userId))
            ?? progress.completedSessions
        let savedDrills = (try? await Firestore.firestore()
            .collection("Users").document(userId).collection("Drills")
            .count.getAggregation(source: .server).count.intValue) ?? 0
        return Totals(sessions: sessions,
                      drills: max(progress.completedDrills, savedDrills),
                      weeklyWins: progress.weeklyWins)
    }

    /// Gives the user every badge whose target they've reached and that they don't
    /// have yet. Safe to call any time (the profile calls it on load, so badges for
    /// milestones reached earlier are caught up). `sourceId` is the session or drill
    /// that triggered the check. Pass `totals` if they're already loaded.
    static func evaluate(userId: String, sourceId: String? = nil, totals: Totals? = nil) async throws {
        let current: Totals
        if let totals { current = totals } else { current = try await self.totals(userId: userId) }
        let have = Set(try await earnedRef(userId).getDocuments().documents.map(\.documentID))

        let batch = Firestore.firestore().batch()
        var awarded = 0
        for def in AchievementCatalog.all where !have.contains(def.id) {
            guard total(for: def.category, in: current) >= def.target else { continue }
            let earned = EarnedAchievement(userId: userId, achievementId: def.id,
                                           earnedAt: Date(), sourceId: sourceId)
            try batch.setData(from: earned, forDocument: earnedRef(userId).document(def.id))
            awarded += 1
        }
        if awarded > 0 { try await batch.commit() }
    }

    /// Every badge this user has earned. A record that can't be read is skipped
    /// rather than hiding every badge.
    static func fetchEarned(userId: String) async throws -> [EarnedAchievement] {
        try await earnedRef(userId).getDocuments().documents.compactMap { document in
            if let earned = try? document.data(as: EarnedAchievement.self) { return earned }
            // Older or hand-made records: the document ID is the badge ID.
            return EarnedAchievement(
                userId: userId,
                achievementId: document.get("achievementId") as? String ?? document.documentID,
                earnedAt: (document.get("earnedAt") as? Timestamp)?.dateValue() ?? Date(),
                sourceId: document.get("sourceId") as? String
            )
        }
    }

    /// Takes back session badges the user no longer qualifies for, e.g. after deleting
    /// a session dropped them below a badge's target. Returns the badges removed.
    /// Only session badges: drill, streak and weekly-win badges don't depend on sessions.
    @discardableResult
    static func revokeUnmetSessionBadges(userId: String, totals: Totals? = nil) async throws -> [AchievementDefinition] {
        let current: Totals
        if let totals { current = totals } else { current = try await self.totals(userId: userId) }
        let have = Set(try await earnedRef(userId).getDocuments().documents.map(\.documentID))

        let unmet = AchievementCatalog.all.filter {
            $0.category == .sessions && have.contains($0.id) && current.sessions < $0.target
        }
        guard !unmet.isEmpty else { return [] }
        let batch = Firestore.firestore().batch()
        unmet.forEach { batch.deleteDocument(earnedRef(userId).document($0.id)) }
        try await batch.commit()
        return unmet
    }

    private static func total(for category: AchievementDefinition.Category, in totals: Totals) -> Int {
        switch category {
        case .sessions:   totals.sessions
        case .drills:     totals.drills
        case .weeklyWins: totals.weeklyWins
        case .streak:     0 // streak badges come from StreakAchievementService
        }
    }
}
