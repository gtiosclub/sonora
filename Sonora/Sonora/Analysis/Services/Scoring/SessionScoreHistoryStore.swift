import FirebaseFirestore

struct SessionScoreHistoryStore {
    /// This user's scores for every completed session, oldest to newest.
    /// Reads the same sessions as Past sessions (SessionHistoryService), so the
    /// heatmap and the history list always match.
    func history(forUserID userID: String) async throws -> [SessionSkillScore] {
        // Delegates to the shared source so Progress, the heatmap and Past sessions
        // always agree. Per-user resolution (incl. debates' `userScores` map) happens
        // in `SessionHistoryService` via `Session.ownSkillScore(for:)`.
        try await SessionHistoryService.skillScores(userID: userID)
    }

    /// Each completed session's overall, oldest to newest, scored with that session's
    /// own speech type (`SessionScorer.overall`). For trends and sparklines.
    func overallHistory(forUserID userID: String) async throws -> [(sessionID: String, overall: Int)] {
        try await SessionHistoryService.datedSkillScores(userID: userID).map {
            ($0.score.id, SessionScorer.overall(for: $0.score, speechType: $0.mode.speechType))
        }
    }
}

#if DEBUG
import SwiftUI

struct SessionScoreHistoryDebugView: View {
    let userID: String
    @State private var scores: [SessionSkillScore] = []

    var body: some View {
        List(scores) { Text(String(describing: $0)).font(.caption.monospaced()) }
            .task {
                scores = (try? await SessionScoreHistoryStore().history(forUserID: userID)) ?? []
                scores.forEach { print($0) }
            }
    }
}
#endif
