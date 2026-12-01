//
//  User.swift
//  Sonora
//
//  Created by Shreeya Garg on 9/13/26.
//

import Foundation

struct User: Codable, Equatable, Identifiable {
    var id: String {userId} // conform to identifiable
    // MARK: MANDATORY
    var userId: String
    
    //basic contact and profile information about user
    var username: String
    var email: String
    var lastLogin: Date
    
    //user's current drill streak and streak freezes left
    var streak: Int
    var streakFreezes: Int
    
    //users' previous drills
    var pastDrills: [Drill]
    
    // MARK: MANDATORY
    
    // MARK: FOR STREAK LOGIC
    var lastDrillDate: Date?

    /// Name entered at onboarding (Users/{uid}.fullName). Empty or missing for some users.
    var fullName: String? = nil

    /// The user's name, or their username when no name was entered.
    var displayName: String {
        let name = (fullName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? username : name
    }
    
    /// Resets the streak when it has lapsed. Call when the app opens.
    /// A streak survives a missed day if a streak freeze is left (StreakService uses it
    /// on the next drill); two or more missed days always reset it.
    mutating func checkStreak(now: Date = Date()) {
        guard let lastDrillDate = lastDrillDate else {
            streak = 0
            return
        }

        let daysSinceLastDrill = User.daysBetween(lastDrillDate, now)
        let allowedGap = streakFreezes > 0 ? 2 : 1

        if daysSinceLastDrill > allowedGap {
            streak = 0
        }
    }

    /// Whole calendar days between two dates in the device's time zone (yesterday -> today = 1).
    nonisolated static func daysBetween(_ start: Date, _ end: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: start),
            to: calendar.startOfDay(for: end)
        ).day ?? 0
    }
}


extension User {
    /// A brand-new user with empty defaults. Used at sign up.
    static func makeNew(userId: String, username: String, email: String) -> User {
        func emptySkill() -> Skill {
            Skill(id: UUID().uuidString, score: 50, summary: "")
        }

        return User(
            userId: userId,
            username: username,
            email: email,
            lastLogin: Date(),
            streak: 0,
            streakFreezes: 0,
            pastDrills: [],
//            skillProfile: SkillProfile(
//                id: UUID().uuidString,
//                userId: userId,
//                content: emptySkill(),
//                clarity: emptySkill(),
//                confidence: emptySkill(),
//                engaging: emptySkill()
//            ),
//            preferenceProfile: PreferenceProfile(
//                id: UUID().uuidString,
//                userId: userId,
//                modes: []
//            )
        )
    }
}
