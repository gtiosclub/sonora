//
//  SkillProfileService.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 10/1/26.
//

import FirebaseFirestore

enum SkillProfileService {
    // Same collection AuthManager.signUp writes to
    private static var profiles: CollectionReference {
        Firestore.firestore().collection("SkillProfile")
    }

    // Add SkillProfile to Firebase
    static func add(_ profile: SkillProfile, for userId: String) async throws {
        try await profiles.document(userId).setData(from: profile)
    }

    // Get User's SkillProfile from Firebase
    static func fetch(for userId: String) async throws -> SkillProfile? {
        let snapshot = try await profiles.document(userId).getDocument()
        guard snapshot.exists else { return nil }
        return try snapshot.data(as: SkillProfile.self)
    }

    // Update existing SkillProfile in Firebase
    static func update(_ profile: SkillProfile, for userId: String) async throws {
        try await profiles.document(userId).setData(from: profile, merge: true)
    }

    /// Rebuilds the user's SkillProfile from all their completed sessions and drills
    /// (see `SkillProfile.make` for the weighting) and saves it, so everyone reading
    /// `SkillProfile` (Profile, matching, the opponent card, XP) sees their real
    /// averages. Returns the profile, or nil if nothing they've done is scored yet.
    ///
    /// `includingSession` / `includingDrill` is one that was just saved, in case it
    /// isn't in what's read back yet. After a session, call this after
    /// `recordSessionCompletion`, which measures XP against the profile as it was.
    @discardableResult
    static func refresh(for userId: String,
                        includingSession latest: (score: SessionSkillScore, mode: Session.Mode)? = nil,
                        includingDrill newDrill: Drill? = nil) async throws -> SkillProfile? {
        async let sessionsRead = SessionHistoryService.datedSkillScores(userID: userId)
        async let drillsRead = DrillCompletionService.completedDrills(userId: userId)
        var sessions = try await sessionsRead
        // Drills are extra: if they can't be read, sessions alone still count.
        var drills = (try? await drillsRead) ?? []

        if let latest {
            if let i = sessions.firstIndex(where: { $0.score.id == latest.score.id }) {
                sessions[i].score = latest.score
            } else {
                sessions.append((Date(), latest.mode, latest.score))
            }
        }
        if let newDrill, !drills.contains(where: { $0.id == newDrill.id }) {
            drills.append(newDrill)
        }

        let samples = sessions.map {
            SkillProfile.Sample(session: $0.score, date: $0.date, speechType: $0.mode.speechType)
        }
            + drills.compactMap(SkillProfile.Sample.init(drill:))
        let previous = try? await fetch(for: userId)
        guard let profile = SkillProfile.make(userId: userId, from: samples, previous: previous) else {
            return nil
        }
        if profile != previous { try await update(profile, for: userId) }
        return profile
    }
}
