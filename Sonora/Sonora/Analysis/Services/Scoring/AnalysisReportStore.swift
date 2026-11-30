//
//  AnalysisReportStore.swift
//  Sonora
//
//  Created by Dev Patel on 11/22/26.
//


import FirebaseFirestore

struct AnalysisReportStore {

    /// Writes the mapped SessionSkillScore and the summary onto the existing Session document,
    /// then awards XP and checks achievements for the user.
    /// Throws if the session document doesn't exist.
    func save(_ report: AnalysisReport, sessionID: String, userID: String) async throws {
        let skillScore = SessionScoreMapper().make(from: report.scores, sessionID: sessionID, userID: userID)
        let encoded = try Firestore.Encoder().encode(skillScore)

        let ref = Firestore.firestore().collection("Sessions").document(sessionID)
        try await ref.updateData([
            "sessionSkillScore": encoded,
            "summary": report.summary
        ])

        // Idempotent: countedFor marker prevents double-counting.
        try await UserProgressService.recordSessionCompletion(
            sessionID: sessionID, userId: userID, scores: skillScore
        )
    }
}