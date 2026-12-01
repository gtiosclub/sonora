//
//  Session+DisplayHelpers.swift
//  Sonora
//

import SwiftUI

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

    /// Win/loss for a human debate from this user's perspective, or nil when there's no
    /// badge to show (not a human debate, a tie, or analyzed before the winner was stored).
    func debateOutcome(for userID: String?) -> DebateOutcome? {
        guard mode == .debate, opponentType == .human,
              let winner = debateWinnerUserID, !winner.isEmpty,
              let userID else { return nil }
        return winner == userID ? .win : .loss
    }
}

/// A debater's result, shown as a small badge next to "Debate" in history rows.
enum DebateOutcome {
    case win, loss

    var label: String { self == .win ? "Win" : "Loss" }
    var symbol: String { self == .win ? "trophy.fill" : "xmark" }
    /// App-palette shades: olive green for a win, a muted rust-red for a loss.
    var color: Color { self == .win ? HomeColor.olive : Color(hex: 0xC2564A) }
}

/// Small pill shown beside the "Debate" title: green trophy for a win, red x for a loss.
struct DebateOutcomeBadge: View {
    let outcome: DebateOutcome

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: outcome.symbol)
                .font(.system(size: 9, weight: .bold))
            Text(outcome.label)
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(outcome.color, in: Capsule())
        .accessibilityLabel("Debate \(outcome.label)")
    }
}

// `overallScore(for:)` and `detailText(for:)` (per-viewer, so a debate shows the
// viewer's own scores rather than whoever's single score last landed on the doc) live
// in RecentSessionRow.swift. There is intentionally no user-agnostic version: reading
// the single `sessionSkillScore` field directly showed the opponent's score on debates.
