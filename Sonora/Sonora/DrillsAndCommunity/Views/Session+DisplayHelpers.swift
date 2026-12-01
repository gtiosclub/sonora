//
//  Session+DisplayHelpers.swift
//  Sonora
//

import Foundation

extension Session.Mode {
    var homeTitle: String {
        switch self {
        case .interview: return "Mock Interview"
        case .debate: return "Debate"
        case .speech: return "Speech"
        }
    }
}

extension Session {
    /// "Today", "Yesterday", or a short date string.
    var dayText: String {
        let date = startTime ?? createdAt
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// `averageScore(for:)` and `detailText(for:)` (per-viewer, so a debate shows the
// viewer's own scores rather than whoever's single score last landed on the doc) live
// in RecentSessionRow.swift. There is intentionally no user-agnostic version: reading
// the single `sessionSkillScore` field directly showed the opponent's score on debates.
