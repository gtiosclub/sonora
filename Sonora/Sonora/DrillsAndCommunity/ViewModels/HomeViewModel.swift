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
    /// The user's most recent scored session, the same one the Progress tab's
    /// "latest" skills show. nil until loaded, or when no session has been scored.
    private(set) var latestScores: SessionSkillScore?
    /// Completed sessions, counted from the same list Past sessions shows.
    private(set) var completedSessionCount: Int = 0

    func load(userId: String) async {
        // Home is rebuilt (new view model) each time the tab is selected. Show the
        // last-loaded numbers right away instead of zeros, then refresh below.
        seedFromCache(userId: userId)

        async let progress = try? UserProgressService.fetch(for: userId)
        // Same source as the Progress tab, so Home's skill scores match it.
        async let scores = try? SessionScoreHistoryStore().history(forUserID: userId)
        async let completed = try? SessionHistoryService.fetchCompletedSessions(userID: userId)

        let (fetchedProgress, fetchedScores, fetchedSessions) = await (progress, scores, completed)

        self.progress = fetchedProgress
        if let fetchedScores { self.latestScores = fetchedScores.last }   // oldest first
        // Count from the live session list; fall back to the stored count if the fetch failed (e.g. offline).
        self.completedSessionCount = fetchedSessions?.count ?? fetchedProgress?.completedSessions ?? 0

        saveToCache(userId: userId)
    }

    // MARK: - Cross-visit cache
    // Keeps the last load per user so a freshly created view model paints the correct
    // numbers immediately; `load` then refreshes and re-caches.
    private struct Snapshot {
        var progress: UserProgress?
        var latestScores: SessionSkillScore?
        var completedSessionCount: Int
    }
    private static var cache: [String: Snapshot] = [:]

    private func seedFromCache(userId: String) {
        guard let snap = Self.cache[userId] else { return }
        progress = snap.progress
        latestScores = snap.latestScores
        completedSessionCount = snap.completedSessionCount
    }

    private func saveToCache(userId: String) {
        Self.cache[userId] = Snapshot(progress: progress, latestScores: latestScores,
                                      completedSessionCount: completedSessionCount)
    }

    private var allSkills: [(name: String, score: Int)] {
        guard let s = latestScores else { return [] }
        return [("Content", s.content.score), ("Clarity", s.clarity.score),
                ("Confidence", s.confidence.score), ("Engagement", s.engagement.score)]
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
