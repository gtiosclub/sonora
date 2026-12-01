//
//  HeatMapViewModel.swift
//  Sonora
//
//  Created by Jocelyn Chen on 10/1/26.
//

import Foundation
import Combine

enum HeatMapMetric: String, CaseIterable, Identifiable {
    case score = "Score"              // raw 0-100 score
    case improvement = "Improvement"  // change vs. the previous session


    var id: String { rawValue }
}

final class HeatMapViewModel: ObservableObject {
    @Published var sessionScores: [SessionSkillScore]
    @Published var metric: HeatMapMetric = .score
    @Published var lowestColor: RGBColor
    @Published var highestColor: RGBColor

    /// Shown for Content cells that weren't scored (score 0), so they read as "no data"
    /// rather than a real low score on the gradient.
    static let unscoredColor = RGBColor(red: 0.90, green: 0.90, blue: 0.92)

    /// Row order of the grid (y-axis). Labels and key paths stay in sync.
    static let skillRows: [(name: String, keyPath: KeyPath<SessionSkillScore, Skill>)] = [
        ("Content", \.content),
        ("Engagement", \.engagement),
        ("Clarity", \.clarity),
        ("Confidence", \.confidence)
    ]
 
    var skills: [String] { Self.skillRows.map(\.name) }

    var legendLabels: (low: String, high: String) {
        switch metric {
        case .score: return ("Low", "High")
        case .improvement: return ("Declined", "Improved")
        }
    }
    
    init(
        sessionScores: [SessionSkillScore] = [],
        lowestColor: RGBColor = RGBColor(red: 0.85, green: 0.93, blue: 0.97),
        highestColor: RGBColor = RGBColor(red: 0.16, green: 0.45, blue: 0.62)
    ) {
        self.sessionScores = sessionScores
        self.lowestColor = lowestColor
        self.highestColor = highestColor
    }

    /// Rows = skills (y-axis), columns = sessions (x-axis, oldest to newest).
    var grid: [[RGBColor]] {
        Self.heatMapFormation(
            lowest: lowestColor,
            highest: highestColor,
            sessions: sessionScores,
            metric: metric
        )
    }

    /// The most recent sessions shown, in the same order as the grid's columns.
    var displayedSessions: [SessionSkillScore] {
        Self.prepare(sessionScores)
    }

    // MARK: - HeatMapFormation

    /// Input:  lowest color, highest color, 5-15 sessions
       /// Output: 2D array of colors, [skillRow][sessionColumn]
       static func heatMapFormation(
           lowest: RGBColor,
           highest: RGBColor,
           sessions: [SessionSkillScore],
           metric: HeatMapMetric
       ) -> [[RGBColor]] {
           let sessions = prepare(sessions)
           guard !sessions.isEmpty else { return [] }
    
           // 1. Raw numbers: one row per skill, one column per session
           let scoreRows: [[Double]] = skillRows.map { row in
               sessions.map { Double(min(max($0[keyPath: row.keyPath].score, 0), 100)) }
           }
    
           let values: [[Double]] = scoreRows.map { scores in
               switch metric {
               case .score:
                   return scores
               case .improvement:
                   return scores.indices.map { i in
                       i == 0 ? 0 : scores[i] - scores[i - 1]
                   }
               }
           }
    
           // 2. Normalize each number to 0...1
           let normalized: [[Double]]
           switch metric {
           case .score:
               normalized = values.map { $0.map { $0 / 100.0 } }
           case .improvement:
               // Symmetric around 0, so "no change" lands in the middle of the gradient
               let maxAbs = values.flatMap { $0 }.map { abs($0) }.max() ?? 0
               normalized = values.map {
                   $0.map { maxAbs == 0 ? 0.5 : (($0 / maxAbs) + 1) / 2 }
               }
           }
    
           // 3. Map 0...1 onto the lowest-highest color gradient
           var grid = normalized.map { row in
               row.map { RGBColor.interpolate(from: lowest, to: highest, t: $0) }
           }

           // Content (optional skill) with score 0 means "not scored", not a real low
           // score — show those cells neutral instead of the gradient's lowest color.
           if let contentRow = skillRows.firstIndex(where: { $0.name == "Content" }),
              contentRow < grid.count {
               for (col, session) in sessions.enumerated() where session.content.score <= 0 {
                   grid[contentRow][col] = unscoredColor
               }
           }
           return grid
       }

    /// Sort oldest to newest and keep the latest 15.
    private static func prepare(_ sessions: [SessionSkillScore]) -> [SessionSkillScore] {
        Array(sessions.suffix(15))
    }
}
