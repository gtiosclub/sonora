//
//  StreakService.swift
//  Sonora
//

import Foundation
import FirebaseFirestore

/// Daily drill streak: one or more finished drills on a calendar day counts that day.
enum StreakService {
    /// Drills a day for the daily goal. One drill a day keeps the streak going, so
    /// Practice and the drill feedback screen both use this.
    static let dailyGoalDrills = 1

    struct Result {
        let streak: Int
        /// A streak freeze covered a missed day.
        let usedFreeze: Bool
        /// A drill was already finished today, so the streak didn't change.
        let alreadyCountedToday: Bool
    }

    /// The streak after a drill finished at `now`. Pure, so it's easy to test.
    /// - first drill ever, or 2+ missed days (or 1 missed day with no freeze) → 1
    /// - drilled yesterday → +1
    /// - missed exactly one day with a freeze left → +1, one freeze used
    /// - already drilled today → unchanged
    nonisolated static func next(
        streak: Int,
        lastDrillDate: Date?,
        freezes: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> (streak: Int, freezes: Int, usedFreeze: Bool, alreadyToday: Bool) {
        guard let lastDrillDate else { return (1, freezes, false, false) }

        switch User.daysBetween(lastDrillDate, now, calendar: calendar) {
        case ..<1:
            return (max(streak, 1), freezes, false, true)
        case 1:
            return (streak + 1, freezes, false, false)
        case 2 where freezes > 0:
            return (streak + 1, freezes - 1, true, false)
        default:
            return (1, freezes, false, false)
        }
    }

    /// Records a finished drill on the user's doc (streak, streakFreezes, lastDrillDate),
    /// then syncs the streak badge. A transaction, so two quick drills can't both add a day.
    @discardableResult
    static func recordDrill(userId: String, at date: Date = Date()) async throws -> Result {
        let db = Firestore.firestore()
        let ref = db.collection("Users").document(userId)

        // @Sendable: Firestore runs this off the main thread.
        let raw = try await db.runTransaction { @Sendable (txn, errorPointer) -> Any? in
            let snap: DocumentSnapshot
            do { snap = try txn.getDocument(ref) }
            catch { errorPointer?.pointee = error as NSError; return nil }

            let next = Self.next(
                streak: snap.get("streak") as? Int ?? 0,
                lastDrillDate: (snap.get("lastDrillDate") as? Timestamp)?.dateValue(),
                freezes: snap.get("streakFreezes") as? Int ?? 0,
                now: date
            )
            txn.updateData([
                "streak": next.streak,
                "streakFreezes": next.freezes,
                "lastDrillDate": Timestamp(date: date)
            ], forDocument: ref)
            return [next.streak, next.usedFreeze ? 1 : 0, next.alreadyToday ? 1 : 0]
        }

        let values = raw as? [Int] ?? []
        let result = Result(
            streak: values.first ?? 0,
            usedFreeze: values.count > 1 && values[1] == 1,
            alreadyCountedToday: values.count > 2 && values[2] == 1
        )

        // Best-effort: a badge write failing shouldn't undo the streak.
        do {
            try await StreakAchievementService.syncStreakAchievement(userId: userId, streak: result.streak)
        } catch {
            print("Streak badge sync failed: \(error.localizedDescription)")
        }
        return result
    }
}
