//
//  RecentSessionRow.swift
//  Sonora
//
//  One completed session as a card row: Tuxley's mood, "Debate · Today" and
//  "Tech · 12 min · 3/5". Used by the Practice tab's Recent sessions.
//

import SwiftUI

struct RecentSessionRow: View {
    let session: Session
    /// Whose scores to show (a 1:1 session holds both participants').
    let userID: String?

    var body: some View {
        HStack(spacing: 14) {
            Tuxley(mood: TuxleyMood(score: session.averageScore(for: userID) ?? 70))
                .padding(6)
                .frame(width: 44, height: 44)
                .background(Color(hex: 0xF4F3FA), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(session.mode.homeTitle) · \(session.dayText)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    if let outcome = session.debateOutcome(for: userID) {
                        DebateOutcomeBadge(outcome: outcome)
                    }
                }
                Text(session.detailText(for: userID))
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(HomeColor.text)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}

// homeTitle and dayText live in Session+DisplayHelpers.swift. These versions take the
// viewer's id, so a 1:1 session shows their own scores, not the other person's.
extension Session {
    /// Average of the 4 skill scores (0-100) for a participant. Resolves per user so a
    /// debate shows the viewer's own scores; nil when the session isn't scored for them.
    func averageScore(for userID: String?) -> Int? {
        guard let s = skillScore(for: userID) else { return nil }
        return (s.content.score + s.engagement.score + s.clarity.score + s.confidence.score) / 4
    }

    /// "Tech · 12 min · 3/5"
    func detailText(for userID: String?) -> String {
        [
            topic.map { "\($0)".capitalized },
            durationSeconds.map { "\(max(1, Int($0) / 60)) min" },
            averageScore(for: userID).map { "\(Int((Double($0) / 20).rounded()))/5" }
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}
