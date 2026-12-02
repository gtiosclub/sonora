//
//  SessionDeletionService.swift
//  Sonora
//
//  Deletes one of the user's sessions and undoes everything it fed into: the
//  completed-session count, lifetime and weekly XP (and so the level), session
//  badges, skill averages / overall score, the heatmap and Past sessions, speaking
//  time, the stored analysis and transcript, and posts that shared the session.
//

import Foundation
import FirebaseFirestore

enum SessionDeletionService {

    /// What the deletion took back, for the confirmation message.
    struct Result {
        var xpRemoved: Int
        var badgesRevoked: [AchievementDefinition]
        var postsDeleted: Int
    }

    enum DeletionError: LocalizedError {
        case notFound
        case notParticipant

        var errorDescription: String? {
            switch self {
            case .notFound: "This session no longer exists."
            case .notParticipant: "This session isn't in your history."
            }
        }
    }

    /// Deletes `sessionID` from `userId`'s history.
    ///
    /// - A solo/AI session is deleted outright, with its analysis, transcript and
    ///   recordings.
    /// - A session shared with another person only removes this user from it (their
    ///   scores, feedback and per-user analysis); the other person keeps the session
    ///   in their own history.
    ///
    /// The counters (completed sessions, lifetime XP, this week's leaderboard XP) are
    /// changed in one transaction with the session itself, so they can't drift apart.
    /// Everything else is rebuilt from what's left afterwards.
    @discardableResult
    static func delete(sessionID: String, userId: String) async throws -> Result {
        let db = Firestore.firestore()
        let sessionRef = db.collection("Sessions").document(sessionID)

        let snapshot = try await sessionRef.getDocument(source: .server)
        guard snapshot.exists else { throw DeletionError.notFound }
        let participants = snapshot.get("participants") as? [String] ?? []
        guard participants.contains(userId) else { throw DeletionError.notParticipant }
        let session = try? decodeSession(snapshot)

        let isShared = participants.contains { $0 != userId }
        let counted = (snapshot.get("countedFor") as? [String] ?? []).contains(userId)

        // XP to take back: the amount recorded when it was awarded, or for sessions
        // counted before that was recorded, the same formula re-run against the skill
        // profile the user had just before this session.
        var xp = 0
        var weekKey = snapshot.get("xpWeek.\(userId)") as? String
        if counted {
            if let stored = (snapshot.get("xpAwarded.\(userId)") as? NSNumber)?.intValue {
                xp = stored
            } else if let session {
                xp = await estimatedXP(for: session, userId: userId)
            }
            if weekKey == nil, let session { weekKey = LeaderboardWeek.key(for: session.sortDate) }
        }

        // 1. The session and the counters, together.
        let progressRef = db.collection("UserProgress").document(userId)
        let weeklyRef = weekKey.map { LeaderboardWeek.usersCollection(weekKey: $0).document(userId) }
        let xpToRemove = xp
        let ownsSingleScore = (snapshot.get("sessionSkillScore.userId") as? String) == userId

        _ = try await db.runTransaction { txn, errorPointer in
            let progress: DocumentSnapshot
            var weekly: DocumentSnapshot?
            do {
                progress = try txn.getDocument(progressRef)
                if counted, xpToRemove > 0, let weeklyRef { weekly = try txn.getDocument(weeklyRef) }
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }

            if isShared {
                var update: [AnyHashable: Any] = [
                    "participants": FieldValue.arrayRemove([userId]),
                    "countedFor": FieldValue.arrayRemove([userId]),
                    "userScores.\(userId)": FieldValue.delete(),
                    "xpAwarded.\(userId)": FieldValue.delete(),
                    "xpWeek.\(userId)": FieldValue.delete()
                ]
                if ownsSingleScore {
                    update["sessionSkillScore"] = FieldValue.delete()
                    update["summary"] = FieldValue.delete()
                }
                txn.updateData(update, forDocument: sessionRef)
            } else {
                txn.deleteDocument(sessionRef)
            }

            if counted, progress.exists {
                let sessions = (progress.get("completedSessions") as? NSNumber)?.intValue ?? 0
                let lifetime = (progress.get("lifetimeXP") as? NSNumber)?.intValue ?? 0
                txn.updateData([
                    "completedSessions": max(0, sessions - 1),
                    "lifetimeXP": max(0, lifetime - xpToRemove)
                ], forDocument: progressRef)
            }
            if let weekly, weekly.exists, let weeklyRef {
                let weekXP = (weekly.get("xp") as? NSNumber)?.intValue ?? 0
                txn.updateData(["xp": max(0, weekXP - xpToRemove)], forDocument: weeklyRef)
            }
            return nil
        }

        // 2. Stored analysis. Best-effort: the session is already out of the history,
        //    so a leftover document here is never shown.
        await deleteFeedback(sessionRef: sessionRef, userId: userId, everyone: !isShared)
        var stored = ["\(sessionID)__\(userId)"]
        if !isShared { stored.append(sessionID) }
        for id in stored {
            try? await db.collection("Reports").document(id).delete()
            try? await db.collection("Transcripts").document(id).delete()
        }
        if !isShared { try? await db.collection("DebateReports").document(sessionID).delete() }

        // Recordings: only when nobody else's history still points at them.
        if !isShared, let session {
            let paths = Set([session.video].compactMap { $0 } + (session.videos?.values.map { $0 } ?? []))
            await RecordingUploader.delete(paths: Array(paths))
        }
        await MainActor.run { SessionTitles.forget(sessionID: sessionID) }

        // 3. Posts that shared this session.
        let postsDeleted = await deletePosts(sessionID: sessionID, userId: userId)

        // 4. Rebuild what's derived from the remaining history.
        do {
            if try await SkillProfileService.refresh(for: userId) == nil {
                // Nothing scored is left: back to the sign-up defaults.
                try await SkillProfileService.add(SkillProfile.makeNew(userId: userId), for: userId)
            }
        } catch {
            print("SkillProfile rebuild after delete failed: \(error.localizedDescription)")
        }

        var revoked: [AchievementDefinition] = []
        do {
            revoked = try await AchievementService.revokeUnmetSessionBadges(userId: userId)
        } catch {
            print("Badge re-check after delete failed: \(error.localizedDescription)")
        }

        await MainActor.run {
            ProfileViewModel.forgetCache(userId: userId)
            HomeViewModel.forgetCache(userId: userId)
        }

        return Result(xpRemoved: counted ? xp : 0, badgesRevoked: revoked, postsDeleted: postsDeleted)
    }

    // MARK: - Helpers

    /// Re-runs `XPService.sessionXP` against the skill profile built from everything
    /// before this session, i.e. what the user's profile was when it was awarded.
    private static func estimatedXP(for session: Session, userId: String) async -> Int {
        guard let history = try? await SessionHistoryService.datedSkillScores(userID: userId),
              let entry = history.first(where: { $0.score.id == session.id }) else { return 0 }
        let drills = (try? await DrillCompletionService.completedDrills(userId: userId)) ?? []

        let earlier = history
            .filter { $0.score.id != session.id && $0.date < entry.date }
            .map { SkillProfile.Sample(session: $0.score, date: $0.date, speechType: $0.mode.speechType) }
            + drills.filter { $0.date < entry.date }.compactMap(SkillProfile.Sample.init(drill:))
        let before = SkillProfile.make(userId: userId, from: earlier) ?? .makeNew(userId: userId)
        return XPService.sessionXP(scores: entry.score, previous: before)
    }

    /// Deletes this user's Feedback document (or everyone's, for a session being
    /// deleted outright) and its Timestamps, which Firestore doesn't remove with it.
    private static func deleteFeedback(sessionRef: DocumentReference, userId: String, everyone: Bool) async {
        let feedback: [DocumentReference]
        if everyone {
            feedback = (try? await sessionRef.collection("Feedback").getDocuments())?
                .documents.map(\.reference) ?? []
        } else {
            feedback = [sessionRef.collection("Feedback").document(userId)]
        }
        for ref in feedback {
            if let stamps = try? await ref.collection("Timestamps").getDocuments() {
                await deleteAll(stamps.documents.map(\.reference))
            }
            try? await ref.delete()
        }
    }

    /// The user's own posts that shared this session, deleted with their comments.
    private static func deletePosts(sessionID: String, userId: String) async -> Int {
        guard let posts = try? await Firestore.firestore().collection("Posts")
            .whereField("userId", isEqualTo: userId)
            .whereField("associatedSessionId", isEqualTo: sessionID)
            .getDocuments() else { return 0 }
        let service = PostService()
        var deleted = 0
        for post in posts.documents {
            do {
                try await service.deletePost(id: post.documentID)
                deleted += 1
            } catch {
                print("Couldn't delete post \(post.documentID): \(error.localizedDescription)")
            }
        }
        return deleted
    }

    /// Deletes documents in batches (a batch holds at most 500 writes).
    private static func deleteAll(_ refs: [DocumentReference]) async {
        for start in stride(from: 0, to: refs.count, by: 450) {
            let batch = Firestore.firestore().batch()
            refs[start..<min(start + 450, refs.count)].forEach { batch.deleteDocument($0) }
            try? await batch.commit()
        }
    }
}
