//
//  HomeViewModel.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/12/26.
//

import FirebaseFirestore
import Observation

@MainActor
@Observable
final class HomeViewModel {
    private(set) var progress: UserProgress?
    private(set) var skillProfile: SkillProfile?
    /// The three most-recent completed sessions (newest first).
    private(set) var recentSessions: [Session] = []
    /// Ground-truth count derived from the actual Sessions collection.
    private(set) var completedSessionCount: Int = 0

    /// Convenience: the single most-recent session (used by legacy callers).
    var recentSession: Session? { recentSessions.first }

    func load(userId: String) async {
        async let progress = try? UserProgressService.fetch(for: userId)
        // Old SkillProfile docs may not decode; fall back to the sign-up defaults (same as UserProgressService)
        async let skillProfile = (try? SkillProfileService.fetch(for: userId)) ?? SkillProfile.makeNew(userId: userId)
        async let allSessions = (try? Self.fetchAllSessions(userId: userId)) ?? []

        let (fetchedProgress, fetchedProfile, fetchedSessions) = await (progress, skillProfile, allSessions)

        self.progress = fetchedProgress
        self.skillProfile = fetchedProfile
        self.recentSessions = Array(fetchedSessions.prefix(3))
        // Use the live session count as the source of truth; fall back to the
        // UserProgress document only if the session fetch somehow returns nothing
        // (e.g. offline) and the stored count is higher.
        self.completedSessionCount = max(fetchedSessions.count, fetchedProgress?.completedSessions ?? 0)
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

    /// All completed sessions for a user, newest first (used by the full history list and the home screen).
    static func fetchAllSessions(userId: String) async throws -> [Session] {
        let snapshot = try await Firestore.firestore().collection("Sessions")
            .whereField("participants", arrayContains: userId)
            .getDocuments()
        return snapshot.documents
            .compactMap { try? decodeSession($0) }
            .filter { $0.status == .completed }
            .sorted { ($0.startTime ?? $0.createdAt) > ($1.startTime ?? $1.createdAt) }
    }
}
