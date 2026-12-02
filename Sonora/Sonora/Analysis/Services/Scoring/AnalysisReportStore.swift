//
//  AnalysisReportStore.swift
//  Sonora
//
//  Created by Dev Patel on 11/22/26.
//


import FirebaseFirestore

struct AnalysisReportStore {

    /// Saves one participant's analysis.
    ///
    /// - Always writes the scores and summary to `Sessions/{id}/Feedback/{userID}`, the
    ///   per-user record Past sessions and the heatmap read (merged, so the opponent
    ///   rating saved in the same document is kept).
    /// - Also writes `sessionSkillScore` and `summary` onto the Session document (what
    ///   Drills reads), unless the other participant's scores are already there: that
    ///   field holds one user's scores, so it isn't overwritten with someone else's.
    /// - Counts the session for the user (completed sessions, XP, badges), then
    ///   updates their SkillProfile averages.
    ///
    /// `perUser` is for two-person interview/speech, where each participant is scored on
    /// their own turn: the single `sessionSkillScore` field can't hold two people, so the
    /// score is written to `userScores.{userID}` instead (same as debates), which readers
    /// resolve via `Session.skillScore(for:)` / `ownSkillScore(for:)`.
    ///
    /// Throws if the session document doesn't exist.
    func save(_ report: AnalysisReport, sessionID: String, userID: String, perUser: Bool = false) async throws {
        let skillScore = SessionScoreMapper().make(from: report.scores, sessionID: sessionID, userID: userID)
        let encoded = try Firestore.Encoder().encode(skillScore)

        let ref = Firestore.firestore().collection("Sessions").document(sessionID)

        var feedback: [String: Any] = [
            "engagement": report.scores.engagement,
            "confidence": report.scores.confidence,
            "clarity": report.scores.clarity,
            "summary": report.summary,
            "analyzedAt": FieldValue.serverTimestamp()
        ]
        feedback["content"] = report.scores.content ?? FieldValue.delete()
        try await ref.collection("Feedback").document(userID).setData(feedback, merge: true)

        // Counts the session for this user (completed sessions, XP, badges), whoever's
        // scores end up on the session document. Idempotent: the countedFor marker
        // prevents double-counting.
        try await UserProgressService.recordSessionCompletion(
            sessionID: sessionID, userId: userID, scores: skillScore
        )
        let sessionDoc = try await ref.getDocument()

        // After XP (which compares against the old profile): fold this session into
        // the user's SkillProfile. Its mode picks the overall's weights.
        let mode = (sessionDoc.get("mode") as? String).flatMap(Session.Mode.init(rawValue:)) ?? .speech
        await refreshSkillProfile(userID: userID, latest: skillScore, mode: mode)

        // Per-user (interview/speech): keep each participant's own scores under the
        // userScores map; leave the single sessionSkillScore field untouched (it can't
        // represent two people), exactly like debates.
        if perUser {
            try await ref.updateData(["userScores.\(userID)": encoded])
            return
        }

        let existingOwner = sessionDoc.get("sessionSkillScore.userId") as? String
        guard existingOwner == nil || existingOwner == userID || existingOwner == "" else { return }

        try await ref.updateData([
            "sessionSkillScore": encoded,
            "summary": report.summary
        ])
    }

    /// Writes each debater's scores under `userScores.{userID}` so both players'
    /// Progress and Home reflect their own debate. The single `sessionSkillScore`
    /// field can't represent two people, so it's left untouched for debates; readers
    /// resolve per user via `Session.skillScore(for:)`.
    func saveDebate(_ report: DebateReport, sessionID: String) async throws {
        var update: [String: Any] = [:]
        var skillScores: [(userID: String, score: SessionSkillScore)] = []
        for side in report.sides {
            let skillScore = SessionScoreMapper().make(
                from: side.report.scores, sessionID: sessionID, userID: side.userID
            )
            update["userScores.\(side.userID)"] = try Firestore.Encoder().encode(skillScore)
            skillScores.append((side.userID, skillScore))
        }
        guard !update.isEmpty else { return }

        // Mirror the winner onto the session so history rows can show a win/loss badge
        // without loading the full DebateReport. "" means tie/undecided.
        update["debateWinnerUserID"] = report.winnerUserID ?? ""

        let ref = Firestore.firestore().collection("Sessions").document(sessionID)
        try await ref.updateData(update)

        // Count the session for each debater (completed sessions, XP, badges). This is the
        // debate equivalent of the solo `save` path's completion recording: RecordingFinisher
        // now skips the solo SessionAnalyzer/save block for debates, so XP would otherwise
        // never be awarded. Idempotent per user via the `countedFor` marker, so recording
        // both sides here (and from either device) is safe.
        for entry in skillScores {
            try await UserProgressService.recordSessionCompletion(
                sessionID: sessionID, userId: entry.userID, scores: entry.score
            )
        }

        // Also mirror the solo save path's per-user Feedback doc for each debater, so
        // every downstream reader (Drills, Past sessions, heatmap) picks up that
        // debater's own summary and scores. The single `sessionSkillScore`/`summary`
        // fields on the Session doc stay untouched for debates (they can't hold two
        // people); per-user resolution happens via the `userScores` map above.
        for side in report.sides {
            var feedback: [String: Any] = [
                "engagement": side.report.scores.engagement,
                "confidence": side.report.scores.confidence,
                "clarity": side.report.scores.clarity,
                "summary": side.report.summary,
                "analyzedAt": FieldValue.serverTimestamp()
            ]
            feedback["content"] = side.report.scores.content ?? FieldValue.delete()
            try await ref.collection("Feedback").document(side.userID).setData(feedback, merge: true)
        }

        // Each debater's SkillProfile, now that XP is counted and their Feedback is saved.
        for entry in skillScores {
            await refreshSkillProfile(userID: entry.userID, latest: entry.score, mode: .debate)
        }
    }

    /// Rebuilds the user's SkillProfile. A failure is only logged: the session itself
    /// is saved, and the Profile screen rebuilds the SkillProfile on its next load.
    private func refreshSkillProfile(userID: String, latest: SessionSkillScore, mode: Session.Mode) async {
        do {
            try await SkillProfileService.refresh(for: userID, includingSession: (latest, mode))
        } catch {
            print("SkillProfile refresh failed for \(userID): \(error.localizedDescription)")
        }
    }
}