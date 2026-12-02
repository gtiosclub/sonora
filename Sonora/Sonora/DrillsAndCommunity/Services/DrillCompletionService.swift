//
//  DrillCompletionService.swift
//  Sonora
//

import Foundation
import FirebaseFirestore

/// Finishes a drill: saves it, adds XP and badges, and updates the daily streak.
enum DrillCompletionService {
    struct Outcome {
        let drill: Drill
        let xp: Int
        let streak: StreakService.Result
        let newBadges: [AchievementDefinition]
    }

    /// - Parameters:
    ///   - sourceSession: the session the drill was made from; nil for a starter drill.
    ///   - focusSkill: the skill a focus drill targets, with its score in the source
    ///     session. nil = the source session's weakest skill.
    ///   - transcript: what the user said in their recorded response.
    ///   - results: a short summary of how the response scored.
    ///   - skillScore: the drilled skill's score on the response (0...100).
    ///   - scores: all four skill scores of the response, for the user's SkillProfile.
    ///   - improvement: how much the drilled skill improved vs the source session.
    ///   - recordingPath: where the recorded response was uploaded, if it was.
    ///   - id: the drill's document ID. Pass the same one when retrying a failed save so
    ///     the retry overwrites the first attempt instead of adding a second drill.
    ///
    /// Works offline: the drill is saved to the local cache (synced later) and its XP and
    /// streak update is queued in `PendingDrillCredits`, so the outcome still comes back.
    static func complete(
        userId: String,
        mode: Session.Mode,
        kind: any DrillKind,
        prompt: String,
        coachNote: String,
        sourceSession: Session?,
        focusSkill: Skill? = nil,
        duration: Double = 0,
        transcript: String = "",
        summary: String = "",
        results: String = "",
        skillScore: Int? = nil,
        scores: SessionScores? = nil,
        improvement: Int = 0,
        recordingPath: String? = nil,
        recordingIsVideo: Bool? = nil,
        id: String = UUID().uuidString,
        date: Date = Date()
    ) async throws -> Outcome {
        var skill = focusSkill ?? targetSkill(from: sourceSession)
        if let skillScore { skill.score = skillScore }

        let drill = Drill(
            id: id,
            userId: userId,
            transcript: transcript,
            // The AI coaching summary (shown as written feedback); fall back to the
            // drill's coach note when the on-device model wasn't available.
            summary: summary.isEmpty ? coachNote : summary,
            mode: mode,
            date: date,
            duration: duration,
            successCriteria: kind.instruction,
            results: results,
            skill: skill,
            subSkill: kind.title,
            improvement: improvement,
            difficulty: focusSkill != nil ? "focus" : (sourceSession == nil ? "starter" : "standard"),
            sourceSession: sourceSession,
            topic: sourceSession?.topic,
            prompt: prompt,
            taskType: kind as? DrillTaskType,
            drillKind: kind.rawValue,
            recordingPath: recordingPath,
            recordingIsVideo: recordingPath == nil ? nil : recordingIsVideo,
            scores: scores
        )

        // Users/{uid}/Drills/{drillId}. Lands in the local cache straight away and syncs
        // to the server whenever it can, so this works offline too.
        try Firestore.firestore()
            .collection("Users").document(userId)
            .collection("Drills").document(drill.id)
            .setData(from: drill)

        // XP and the streak are transactions, which need the server.
        guard PendingDrillCredits.isOnline else { return await offlineOutcome(for: drill) }

        // Apply drills finished offline first, so the streak sees them in order. Don't
        // hold up the save for them, though (each can take up to 20s): if they aren't
        // through quickly, queue this drill behind them and let the flush that's already
        // running apply it in order.
        if PendingDrillCredits.hasPending {
            let caughtUp = (try? await PendingDrillCredits.withDeadline(seconds: 5) {
                await PendingDrillCredits.flush()
                return !PendingDrillCredits.hasPending
            }) ?? false
            guard caughtUp else {
                let outcome = await offlineOutcome(for: drill)
                // Joins the running flush, or starts one if it ended just before the add.
                Task { await PendingDrillCredits.flush() }
                return outcome
            }
        }

        let previousBadgeIDs = Set(
            ((try? await AchievementService.fetchEarned(userId: userId)) ?? []).map(\.achievementId)
        )

        // +1 completedDrills, XP, weekly XP, badges (safe to call twice for one drill).
        let streak: StreakService.Result
        do {
            try await PendingDrillCredits.withDeadline(seconds: 15) {
                try await UserProgressService.recordDrillCompletion(drill)
            }
            streak = try await PendingDrillCredits.withDeadline(seconds: 15) {
                try await StreakService.recordDrill(userId: userId, at: date)
            }
        } catch where PendingDrillCredits.isConnectionError(error) {
            // Lost the connection partway: finish like an offline drill.
            return await offlineOutcome(for: drill)
        }

        // Drills count toward the skill averages too (1/5 of a session).
        do {
            try await SkillProfileService.refresh(for: userId, includingDrill: drill)
        } catch {
            print("SkillProfile refresh after drill failed: \(error.localizedDescription)")
        }

        let currentBadgeIDs = Set(
            ((try? await AchievementService.fetchEarned(userId: userId)) ?? []).map(\.achievementId)
        )
        let newBadges = AchievementCatalog.all.filter {
            currentBadgeIDs.contains($0.id) && !previousBadgeIDs.contains($0.id)
        }

        return Outcome(drill: drill, xp: XPService.drillXP(for: drill), streak: streak, newBadges: newBadges)
    }

    /// Queues the drill's XP/streak update for when the phone is back online and returns
    /// what it will earn: its XP and the streak worked out from the cached user doc.
    /// Badges wait for the real update.
    private static func offlineOutcome(for drill: Drill) async -> Outcome {
        PendingDrillCredits.add(drill)
        let streak = await StreakService.offlineEstimate(userId: drill.userId, at: drill.date)
        return Outcome(drill: drill, xp: XPService.drillXP(for: drill), streak: streak, newBadges: [])
    }

    /// The user's completed drills (Users/{uid}/Drills), newest first.
    static func completedDrills(userId: String) async throws -> [Drill] {
        let snapshot = try await Firestore.firestore()
            .collection("Users").document(userId)
            .collection("Drills")
            .getDocuments()
        return snapshot.documents
            .compactMap { try? $0.data(as: Drill.self) }
            .sorted { $0.date > $1.date }
    }

    /// The session's weakest skill, which the drill targets. A starter drill has none.
    private static func targetSkill(from session: Session?) -> Skill {
        guard let weakest = session?.sessionSkillScore?.weakest else {
            return Skill(id: "general", score: 0, summary: "")
        }
        return Skill(id: weakest.name.lowercased(), score: weakest.score, summary: "")
    }
}
