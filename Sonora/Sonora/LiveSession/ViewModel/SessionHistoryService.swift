//
//  SessionHistoryService.swift
//  Sonora
//
//  Created by Nidhi Nagumalla on 10/28/26.
//


import Foundation
import FirebaseFirestore

/// The one place that decides which sessions are in a user's history. Past sessions,
/// the heatmap, skill averages and the session counts all read from here, so they
/// always agree with each other.
enum SessionHistoryService {

    private static var sessions: CollectionReference {
        Firestore.firestore().collection("Sessions")
    }

    /// Fetches completed sessions involving the given user,
    /// ordered from most recent to oldest.
    ///
    /// Uses a single-field query (participants only) and filters status on the
    /// device: adding `status ==` would need a composite Firestore index, and
    /// without one the query fails, which is why the heatmap used to stay empty.
    static func fetchCompletedSessions(userID: String) async throws -> [Session] {
        let snapshot = try await sessions
            .whereField("participants", arrayContains: userID)
            .getDocuments()

        let completedSessions = snapshot.documents.compactMap { document -> Session? in
            do {
                // decodeSession sets the id from the document and falls back to a
                // field-by-field decode when the Codable decode fails.
                let session = try decodeSession(document)
                return session.status == .completed ? session : nil
            } catch {
                print("Failed to decode session \(document.documentID): \(error)")
                return nil
            }
        }

        return completedSessions.sorted { $0.sortDate > $1.sortDate }
    }

    /// How many sessions the user has completed (what Past sessions lists).
    static func completedSessionCount(userID: String) async throws -> Int {
        try await fetchCompletedSessions(userID: userID).count
    }

    /// This user's skill scores for each completed session, oldest to newest:
    /// the heatmap's columns. Uses the scores saved on the session when they
    /// belong to this user, otherwise the user's own Feedback document.
    static func skillScores(userID: String) async throws -> [SessionSkillScore] {
        try await datedSkillScores(userID: userID).map(\.score)
    }

    /// `skillScores(userID:)` with when each session happened and its mode, oldest to newest.
    static func datedSkillScores(userID: String) async throws -> [(date: Date, mode: Session.Mode, score: SessionSkillScore)] {
        let oldestFirst = try await fetchCompletedSessions(userID: userID).reversed()

        // Only sessions without this user's scores on the document need an extra read.
        let missing = oldestFirst.filter { $0.ownSkillScore(for: userID) == nil }.map(\.id)
        let feedback: [String: SessionScores] = await withTaskGroup(
            of: (String, SessionScores?).self
        ) { group in
            for sessionID in missing {
                group.addTask {
                    let report = try? await SessionFeedbackService.fetchFeedback(
                        sessionID: sessionID, userID: userID)
                    return (sessionID, report?.scores)
                }
            }
            var found: [String: SessionScores] = [:]
            for await (id, scores) in group { found[id] = scores }
            return found
        }

        let mapper = SessionScoreMapper()
        return oldestFirst.compactMap { session in
            let score = session.ownSkillScore(for: userID)
                ?? feedback[session.id].map { mapper.make(from: $0, sessionID: session.id, userID: userID) }
            return score.map { (session.sortDate, session.mode, $0) }
        }
    }
}

extension Session {
    /// When the session happened: its start time, or when it was created.
    var sortDate: Date { startTime ?? createdAt }

    /// The scores saved on the session document, if they're this user's.
    /// (They're stored once per session, so in a 1:1 session they can be the opponent's.)
    func ownSkillScore(for userID: String) -> SessionSkillScore? {
        // Debates store a per-user map keyed by userID; prefer this user's own entry.
        if let perUser = userScores?[userID] { return perUser }
        guard let score = sessionSkillScore,
              score.userId == userID || score.userId.isEmpty else { return nil }
        return score
    }
}
