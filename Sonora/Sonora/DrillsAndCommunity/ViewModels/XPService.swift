//
//  XPService.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/5/26.
//

import FirebaseFirestore

/// Where a user is on the XP ladder. Tiers have 10 levels each.
struct XPLevel: Equatable {
    var tier: Int           // starts at 1
    var level: Int          // 1...10 within the tier
    var xpIntoLevel: Int    // progress toward the next level
    var xpForLevel: Int     // size of the current level
}

enum XPService {
    // Scores are stored 0-100; the XP formulas use a 0-10 scale
    private static let scoreScale = 10.0

    // A "full session" for tier sizing: average score 70, no improvement -> 50 * 7 = 350 XP
    static let typicalSessionXP = 350

    // MARK: XP equations

    /// Drill (1 score): 12.5 * (10 + improvement on that skill)
    static func drillXP(improvement: Int) -> Int {
        let xp = 12.5 * (10 + Double(improvement) / scoreScale)
        return max(0, Int(xp.rounded()))
    }

    static func drillXP(for drill: Drill) -> Int {
        drillXP(improvement: drill.improvement)
    }

    /// Session: 50 * (avg of the scored skills + avg improvement on them)
    /// Improvement = session score minus the user's current SkillProfile score for that skill.
    /// Content saved as 0 wasn't scored, so it's left out of both averages; it's also
    /// left out of the improvement while the profile has no real Content score yet.
    static func sessionXP(scores: SessionSkillScore, previous: SkillProfile) -> Int {
        let contentScored = scores.content.score > 0
        var scored = [scores.engagement.score, scores.clarity.score, scores.confidence.score]
        var pairs = [
            (scores.engagement.score, previous.engaging.score),
            (scores.clarity.score, previous.clarity.score),
            (scores.confidence.score, previous.confidence.score)
        ]
        if contentScored {
            scored.append(scores.content.score)
            if previous.contentScored ?? true {
                pairs.append((scores.content.score, previous.content.score))
            }
        }
        let avgScore = Double(scored.reduce(0, +)) / Double(scored.count) / scoreScale
        let avgImprovement = Double(pairs.map { $0.0 - $0.1 }.reduce(0, +)) / Double(pairs.count) / scoreScale

        let xp = 50 * (avgScore + avgImprovement)
        return max(0, Int(xp.rounded()))
    }

    // MARK: Tiers and levels

    /// Full sessions needed to clear each tier: 5, then 7.5, then 9.5, then +2 per tier after that
    static func sessionsToClear(tier: Int) -> Double {
        switch tier {
        case 1: return 5
        case 2: return 7.5
        case 3: return 9.5
        default: return 9.5 + 2 * Double(tier - 3)
        }
    }

    static func xpToClear(tier: Int) -> Int {
        Int((sessionsToClear(tier: tier) * Double(typicalSessionXP)).rounded())
    }

    static func level(for totalXP: Int) -> XPLevel {
        var remaining = max(0, totalXP)
        var tier = 1
        while remaining >= xpToClear(tier: tier) {
            remaining -= xpToClear(tier: tier)
            tier += 1
        }

        // 10 equal levels per tier
        let levelSize = xpToClear(tier: tier) / 10
        let levelIndex = min(remaining / levelSize, 9)
        return XPLevel(
            tier: tier,
            level: levelIndex + 1,
            xpIntoLevel: remaining - levelIndex * levelSize,
            xpForLevel: levelSize
        )
    }

    // MARK: Firebase (stored as lifetimeXP on UserProgress/{uid})

    /// Adds XP to the user's running total
    static func awardXP(_ amount: Int, to userId: String) async throws {
        guard amount > 0 else { return }
        try await UserProgressService.record(userId: userId, xp: amount)
    }

    /// The user's total XP (0 if they haven't earned any yet)
    static func fetchXP(for userId: String) async throws -> Int {
        try await UserProgressService.fetch(for: userId).lifetimeXP
    }
}
