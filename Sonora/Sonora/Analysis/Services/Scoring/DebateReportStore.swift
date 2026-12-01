//
//  DebateReportStore.swift
//  Sonora
//

import FirebaseFirestore

/// Persists a debate's two-sided analysis + winner in its own `DebateReports`
/// collection (doc id = sessionID), parallel to `Reports`, so re-opening a debate is
/// instant and identical for both participants.
struct DebateReportStore {

    private var collection: CollectionReference {
        Firestore.firestore().collection("DebateReports")
    }

    /// Writes the debate analysis under the session's id, overwriting any existing one.
    func save(_ report: DebateReport, sessionID: String) async throws {
        let encoded = try Firestore.Encoder().encode(report)
        try await collection.document(sessionID).setData(encoded)
    }

    /// Returns the stored debate analysis for a session, or nil if none is saved yet.
    func load(sessionID: String) async throws -> DebateReport? {
        let snapshot = try await collection.document(sessionID).getDocument()
        guard snapshot.exists else { return nil }
        return try snapshot.data(as: DebateReport.self)
    }
}
