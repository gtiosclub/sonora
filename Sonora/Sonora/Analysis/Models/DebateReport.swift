//
//  DebateReport.swift
//  Sonora
//

import Foundation

/// A debate's analysis for both participants plus the judged winner. Stored once per
/// session (see `DebateReportStore`) so both debaters see the same result and it isn't
/// re-analyzed on every open.
struct DebateReport: Codable, Equatable {

    /// One debater's full analysis, keyed by their userID.
    struct Side: Codable, Equatable {
        let userID: String
        let transcript: Transcript
        let report: AnalysisReport
        let overall: Int
        /// The debater's real display name (username), used for the winner banner and
        /// toggle so they aren't labelled "Debater 0/1". Empty if it couldn't be looked up.
        var displayName: String = ""
    }

    /// The two debaters, in a stable order (index 0 and 1).
    var sides: [Side]
    /// The winning side's userID. Nil = tie / couldn't be decided.
    var winnerUserID: String?
    /// One-line reason for the verdict (from the LLM judge, or a score-based note).
    var rationale: String

    func side(for userID: String) -> Side? { sides.first { $0.userID == userID } }
    func opponentSide(of userID: String) -> Side? { sides.first { $0.userID != userID } }
}
