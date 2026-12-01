//
//  DrillSessionStore.swift
//  Sonora
//
//  Created by Eshaan Dixit on 11/28/26.
//

import Foundation

/// Loads the real sessions drills are generated from.
enum DrillSessionStore {
    /// The user's completed sessions in `mode`, newest first, from the same history
    /// Past sessions shows. See `recentSessions(userId:limit:)`.
    static func recentAnalyzedSessions(
        userId: String,
        mode: Session.Mode,
        limit: Int = 10
    ) async throws -> [Session] {
        try await recentSessions(userId: userId, modes: [mode], limitPerMode: limit)
    }

    /// The user's completed sessions in `modes`, newest first, at most `limitPerMode`
    /// of each mode.
    ///
    /// Each session carries this user's own scores and summary: the ones saved on the
    /// session when they're this user's, otherwise the user's Feedback document (in a
    /// 1:1 session the session document can hold the other person's). A session that
    /// hasn't been analyzed for this user is still listed, with no scores, so the list
    /// matches the user's history; the drill then works from its prompt.
    static func recentSessions(
        userId: String,
        modes: [Session.Mode] = DrillCatalog.modes,
        limitPerMode: Int = 10
    ) async throws -> [Session] {
        let all = try await SessionHistoryService.fetchCompletedSessions(userID: userId)
        var perMode: [Session.Mode: Int] = [:]
        let picked = all.filter { session in
            guard modes.contains(session.mode), perMode[session.mode, default: 0] < limitPerMode else {
                return false
            }
            perMode[session.mode, default: 0] += 1
            return true
        }

        // Only sessions without this user's scores or summary on the document need
        // their Feedback document.
        let missing = picked
            .filter { $0.ownSkillScore(for: userId) == nil || !hasText($0.summary) }
            .map(\.id)
        let reports: [String: AnalysisReport] = await withTaskGroup(
            of: (String, AnalysisReport?).self
        ) { group in
            for sessionID in missing {
                group.addTask {
                    let report = try? await SessionFeedbackService.fetchFeedback(
                        sessionID: sessionID, userID: userId)
                    return (sessionID, report)
                }
            }
            var found: [String: AnalysisReport] = [:]
            for await (id, report) in group { found[id] = report }
            return found
        }

        let mapper = SessionScoreMapper()
        return picked.map { original in
            var session = original
            let report = reports[session.id]
            if let own = session.ownSkillScore(for: userId) {
                session.sessionSkillScore = own
                if !hasText(session.summary), let report, hasText(report.summary) {
                    session.summary = report.summary
                }
            } else if let report {
                session.sessionSkillScore = mapper.make(from: report.scores, sessionID: session.id, userID: userId)
                session.summary = hasText(report.summary) ? report.summary : nil
            } else {
                // Not analyzed for this user: don't show the other person's results.
                session.sessionSkillScore = nil
                session.summary = nil
            }
            return session
        }
    }

    private static func hasText(_ text: String?) -> Bool {
        !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
