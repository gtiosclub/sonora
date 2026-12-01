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
    /// Average of the 4 skill scores (0–100).
    var averageScore: Int? {
        guard let s = sessionSkillScore else { return nil }
        return (s.content.score + s.engagement.score + s.clarity.score + s.confidence.score) / 4
    }

    /// "Today", "Yesterday", or a short date string.
    var dayText: String {
        let date = startTime ?? createdAt
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "Tech · 12 min · 3/5"
    var detailText: String {
        [
            topic.map { "\($0)".capitalized },
            durationSeconds.map { "\(max(1, Int($0) / 60)) min" },
            averageScore.map { "\(Int((Double($0) / 20).rounded()))/5" }
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}
