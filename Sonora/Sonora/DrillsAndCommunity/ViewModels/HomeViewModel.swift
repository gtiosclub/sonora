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
    private(set) var recentSession: Session?
    /// Completed sessions, counted from the same list Past sessions shows.
    private(set) var completedSessionCount: Int?

    func load(userId: String) async {
        async let progress = try? UserProgressService.fetch(for: userId)
        // Old SkillProfile docs may not decode; fall back to the sign-up defaults (same as UserProgressService)
        async let skillProfile = (try? SkillProfileService.fetch(for: userId)) ?? SkillProfile.makeNew(userId: userId)
        async let completed = try? SessionHistoryService.fetchCompletedSessions(userID: userId)
        let sessions = await completed
        (self.progress, self.skillProfile) = await (progress, skillProfile)
        self.recentSession = sessions?.first          // newest first
        self.completedSessionCount = sessions?.count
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
}
