//
//  DebateAnalyzer.swift
//  Sonora
//

import Foundation
import FirebaseFirestore

/// Orchestrates a two-person debate analysis: scores each debater from their own
/// single-speaker clip, removes pauses that happened while the other person was
/// talking, and picks a winner (LLM judge of the arguments, falling back to score).
struct DebateAnalyzer {

    /// `sides` = each participant's userID and their recorded clip, in a stable order.
    /// `prompt` is the debate question, passed to the judge for context.
    func analyze(
        sides: [(userID: String, videoURL: URL)],
        prompt: String?
    ) async -> DebateReport {
        let analyzer = SessionAnalyzer()

        // Score each debater independently from their own clip.
        var scored: [(userID: String, result: SessionAnalyzer.Result)] = []
        for side in sides {
            guard let result = try? await analyzer.analyze(videoURL: side.videoURL, speechType: .debate) else { continue }
            scored.append((side.userID, result))
        }

        scored = Self.maskCrossTalkPauses(scored)

        // Real display names for each scored side (in the same order), so the judge and
        // the winner banner use them instead of "Debater 0/1".
        let names = await Self.displayNames(for: scored.map { $0.userID })

        let (winnerID, rationale) = await Self.decideWinner(scored, names: names, prompt: prompt)

        let reportSides = scored.enumerated().map { index, entry in
            DebateReport.Side(userID: entry.userID, transcript: entry.result.transcript,
                              report: entry.result.report, overall: entry.result.overall,
                              displayName: names.indices.contains(index) ? names[index] : "")
        }
        return DebateReport(sides: reportSides, winnerUserID: winnerID, rationale: rationale)
    }

    /// Looks up each userID's `username` from `Users/{uid}`, in the given order. Missing
    /// lookups yield an empty string, so callers fall back to a generic label.
    private static func displayNames(for userIDs: [String]) async -> [String] {
        var names: [String] = []
        for uid in userIDs {
            let name = try? await Firestore.firestore().collection("Users")
                .document(uid).getDocument().get("username") as? String
            names.append((name ?? nil) ?? "")
        }
        return names
    }

    /// Drops each side's pause findings that overlap the *other* side's speech, so a
    /// debater isn't flagged for "pausing" while the opponent was talking. Approximate:
    /// it assumes both clips share the session clock (no precise offset alignment yet).
    /// Pauses aren't part of the category scores, so this only cleans up the moments.
    private static func maskCrossTalkPauses(
        _ scored: [(userID: String, result: SessionAnalyzer.Result)]
    ) -> [(userID: String, result: SessionAnalyzer.Result)] {
        guard scored.count == 2 else { return scored }
        return scored.enumerated().map { index, entry in
            let otherWords = scored[1 - index].result.transcript.words
            var report = entry.result.report
            report.findings = report.findings.filter { finding in
                guard finding.resolvedKind == .pause else { return true }
                let end = finding.start + finding.duration
                let overlapsOther = otherWords.contains { $0.start < end && $0.end > finding.start }
                return !overlapsOther
            }
            let remainingPauses = report.findings.filter { $0.resolvedKind == .pause }.count
            report.metrics = report.metrics.map {
                $0.name == "Long pauses" ? Metric(name: $0.name, value: Double(remainingPauses)) : $0
            }
            let result = SessionAnalyzer.Result(transcript: entry.result.transcript,
                                                report: report, overall: entry.result.overall)
            return (entry.userID, result)
        }
    }

    private static func decideWinner(
        _ scored: [(userID: String, result: SessionAnalyzer.Result)],
        names: [String],
        prompt: String?
    ) async -> (userID: String?, rationale: String) {
        guard scored.count == 2 else {
            return (scored.first?.userID, "Only one side could be analyzed.")
        }
        let a = scored[0], b = scored[1]

        // Preferred: on-device judge of the arguments, writing its reason with real names.
        let transcripts = scored.map { ContentScorer.condensedText($0.result.transcript) }
        let note: String
        switch await DebateJudge().decide(transcripts: transcripts, names: names, prompt: prompt) {
        case .decided(let index, let reason):
            return (scored[index].userID, reason)
        case .modelUnavailable:
            note = "arguments weren't judged — turn on Apple Intelligence"
        case .couldNotJudge(let why):
            note = why
        }

        // Fallback: decide on the overall delivery score, with an accurate reason.
        if a.result.overall == b.result.overall {
            return (nil, "Too close to call on delivery — \(note)")
        }
        let winner = a.result.overall > b.result.overall ? a : b
        return (winner.userID, "Won on overall delivery score — \(note)")
    }
}
