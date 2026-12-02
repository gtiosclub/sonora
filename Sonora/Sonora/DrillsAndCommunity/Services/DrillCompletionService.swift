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
        date: Date = Date()
    ) async throws -> Outcome {
        var skill = focusSkill ?? targetSkill(from: sourceSession)
        if let skillScore { skill.score = skillScore }

        let drill = Drill(
            id: UUID().uuidString,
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

        let previousBadgeIDs = Set(
            ((try? await AchievementService.fetchEarned(userId: userId)) ?? []).map(\.achievementId)
        )

        // Users/{uid}/Drills/{drillId}
        try Firestore.firestore()
            .collection("Users").document(userId)
            .collection("Drills").document(drill.id)
            .setData(from: drill)

        // +1 completedDrills, XP, weekly XP, badges (safe to call twice for one drill).
        try await UserProgressService.recordDrillCompletion(drill)
        let streak = try await StreakService.recordDrill(userId: userId, at: date)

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
