//
//  TranscriptStore.swift
//  Sonora
//

import FirebaseFirestore

/// Caches a session's transcript in Firestore so re-analysis can reuse it instead
/// of extracting audio and re-running Deepgram every time.
///
/// Stored in its own `Transcripts` collection (doc id = sessionID) rather than on
/// the Session document, so the word list doesn't bloat the Session reads that
/// `SessionScoreHistoryStore` does, and so it stays clear of the 1 MB/doc limit.
struct TranscriptStore {

    private var collection: CollectionReference {
        Firestore.firestore().collection("Transcripts")
    }

    /// Document id for a session's transcript. Interview/speech are scored per turn, so
    /// each participant has a different (trimmed) transcript — those pass `userID` to get
    /// a per-user document (`{sessionID}__{userID}`) and avoid overwriting each other.
    /// Solo/debate reads/writes pass nil and key on the session id, unchanged.
    private func documentID(sessionID: String, userID: String?) -> String {
        userID.map { "\(sessionID)__\($0)" } ?? sessionID
    }

    /// Writes the transcript under the session's id, overwriting any existing one.
    func save(_ transcript: Transcript, sessionID: String, userID: String? = nil) async throws {
        // Encode first so we can use the server-acknowledged async setData.
        let encoded = try Firestore.Encoder().encode(transcript)
        try await collection.document(documentID(sessionID: sessionID, userID: userID)).setData(encoded)
    }

    /// Returns the cached transcript for a session, or nil if none is stored.
    func load(sessionID: String, userID: String? = nil) async throws -> Transcript? {
        let snapshot = try await collection.document(documentID(sessionID: sessionID, userID: userID)).getDocument()
        guard snapshot.exists else { return nil }
        return try snapshot.data(as: Transcript.self)
    }
}
