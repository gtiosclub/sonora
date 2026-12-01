//
//  SpeakingTimeService.swift
//  Sonora
//
//  Total time a user has spent speaking: their completed sessions plus their drill
//  recordings. Shown as "Speaking Time" on profiles.
//

import FirebaseFirestore

enum SpeakingTimeService {
    /// Seconds spoken across completed sessions (Past sessions) and saved drills.
    /// A part that can't be read counts as 0; throws only if neither can be read.
    static func totalSeconds(userId: String) async throws -> Double {
        async let sessions = try? SessionHistoryService.fetchCompletedSessions(userID: userId)
        async let drills = try? Firestore.firestore()
            .collection("Users").document(userId).collection("Drills")
            .getDocuments()
        let (loadedSessions, loadedDrills) = await (sessions, drills)
        guard loadedSessions != nil || loadedDrills != nil else {
            throw URLError(.cannotLoadFromNetwork)
        }
        let sessionSeconds = (loadedSessions ?? []).reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        // Read the raw field so a drill that no longer decodes still counts.
        let drillSeconds = (loadedDrills?.documents ?? []).reduce(0.0) { total, doc in
            total + ((doc.data()["duration"] as? NSNumber)?.doubleValue ?? 0)
        }
        return sessionSeconds + drillSeconds
    }

    /// "40 min" under an hour, otherwise "3.5h" (or "2h").
    nonisolated static func format(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = (seconds / 3600 * 10).rounded() / 10
        return hours == hours.rounded()
            ? "\(Int(hours))h"
            : String(format: "%.1fh", hours)
    }
}
