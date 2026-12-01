//
//  HomeViewModel.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/12/26.
//

import Observation

@MainActor
@Observable
final class HomeViewModel {
    private(set) var progress: UserProgress?
    private(set) var skillProfile: SkillProfile?
    /// The three most-recent completed sessions (newest first).
    private(set) var recentSessions: [Session] = []
    /// Completed sessions, counted from the same list Past sessions shows.
    private(set) var completedSessionCount: Int = 0

    /// Convenience: the single most-recent session (used by legacy callers).
    var recentSession: Session? { recentSessions.first }

    func load(userId: String) async {
        async let progress = try? UserProgressService.fetch(for: userId)
        // Old SkillProfile docs may not decode; fall back to the sign-up defaults (same as UserProgressService)
        async let skillProfile = (try? SkillProfileService.fetch(for: userId)) ?? SkillProfile.makeNew(userId: userId)
        async let completed = try? SessionHistoryService.fetchCompletedSessions(userID: userId)

        let (fetchedProgress, fetchedProfile, fetchedSessions) = await (progress, skillProfile, completed)

        self.progress = fetchedProgress
        self.skillProfile = fetchedProfile
        self.recentSessions = Array((fetchedSessions ?? []).prefix(3))   // newest first
        // Count from the live session list; fall back to the stored count if the fetch failed (e.g. offline).
        self.completedSessionCount = fetchedSessions?.count ?? fetchedProgress?.completedSessions ?? 0
    }

    private var allSkills: [(name: String, score: Int)] {
        guard let p = skillProfile else { return [] }
        return [("Content", p.content.score), ("Clarity", p.clarity.score),
                ("Confidence", p.confidence.score), ("Engagement", p.engaging.score)]
    }

    /// The highest-scoring skill, for the lead progress card
    var strongestSkill: (name: String, score: Int)? {
        allSkills.max(by: { $0.1 < $1.1 })
    }

    /// The two lowest-scoring skills, for the "Skills" card
    var weakestSkills: [(name: String, score: Int)] {
        Array(allSkills.sorted { $0.1 < $1.1 }.prefix(2))
    }

    /// All completed sessions for a user, newest first (used by the full history list).
    /// Goes through the same service as Past sessions so the lists always match.
    static func fetchAllSessions(userId: String) async throws -> [Session] {
        try await SessionHistoryService.fetchCompletedSessions(userID: userId)
    }
}
