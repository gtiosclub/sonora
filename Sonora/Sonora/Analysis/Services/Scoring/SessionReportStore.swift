//
//  SessionReportStore.swift
//  Sonora
//

import FirebaseFirestore

/// Persists a session's full analysis — scores, summary, metrics, findings and the
/// computed overall — so the feedback screen can be reopened without re-running the
/// pipelines, and the result stays identical every time (the Content LLM and summary
/// are non-deterministic, so re-analysis would otherwise drift).
///
/// Stored in its own `Reports` collection (doc id = sessionID), parallel to
/// `Transcripts`, to keep it off the Session reads that Home and the score history do.
/// The lighter `sessionSkillScore` + `summary` still live on the Session document (via
/// `AnalysisReportStore`) for those list/aggregate reads.
struct SessionReportStore {

    /// The analysis plus its overall, so re-opening shows the exact same numbers.
    struct StoredReport: Codable {
        var report: AnalysisReport
        var overall: Int
    }

    private var collection: CollectionReference {
        Firestore.firestore().collection("Reports")
    }

    /// Writes the full analysis under the session's id, overwriting any existing one.
    func save(_ result: SessionAnalyzer.Result, sessionID: String) async throws {
        let stored = StoredReport(report: result.report, overall: result.overall)
        let encoded = try Firestore.Encoder().encode(stored)
        try await collection.document(sessionID).setData(encoded)
    }

    /// Returns the stored analysis for a session, or nil if none is saved yet.
    func load(sessionID: String) async throws -> StoredReport? {
        let snapshot = try await collection.document(sessionID).getDocument()
        guard snapshot.exists else { return nil }
        return try snapshot.data(as: StoredReport.self)
    }
}
