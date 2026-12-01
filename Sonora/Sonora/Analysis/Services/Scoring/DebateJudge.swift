//
//  DebateJudge.swift
//  Sonora
//

import Foundation
import FoundationModels

/// Decides which debater argued more persuasively using the on-device model. Judges
/// argument substance, evidence and rebuttals — not delivery.
struct DebateJudge {

    /// Per side, so the two transcripts together stay well inside the model's context
    /// window (the judge sends both; Content only sends one).
    private static let maxWords = 300

    /// Why a verdict wasn't produced, so the caller can show an accurate reason rather
    /// than always blaming Apple Intelligence being off.
    enum Outcome {
        case decided(winnerIndex: Int, reason: String)
        case modelUnavailable               // Apple Intelligence off / not ready
        case couldNotJudge(String)          // too short, or the model call failed
    }

    /// Structured verdict so the model can only return a valid side + a short reason.
    @Generable
    struct Verdict {
        @Guide(description: "The stronger debater: 0 for the first transcript, 1 for the second", .range(0...1))
        var winner: Int
        @Guide(description: "One sentence under 20 words explaining who argued more persuasively and why, referring to the debaters by the names given")
        var reason: String
    }

    /// `transcripts` must have exactly two entries (side 0 and side 1). `names` are the
    /// debaters' real display names in the same order, so the model writes its reason
    /// using their names rather than "Debater 0/1". Falls back to "Debater 0/1" for any
    /// name that's empty.
    func decide(transcripts: [String], names: [String] = [], prompt: String?) async -> Outcome {
        guard transcripts.count == 2 else { return .couldNotJudge("Need both sides to judge.") }
        guard SystemLanguageModel.default.isAvailable else { return .modelUnavailable }
        let a = Self.condense(transcripts[0])
        let b = Self.condense(transcripts[1])
        // Need enough from both sides to judge fairly.
        guard a.split(separator: " ").count >= 10, b.split(separator: " ").count >= 10 else {
            return .couldNotJudge("Not enough was said to judge the arguments.")
        }

        let nameA = names.indices.contains(0) && !names[0].isEmpty ? names[0] : "Debater 0"
        let nameB = names.indices.contains(1) && !names[1].isEmpty ? names[1] : "Debater 1"

        let session = LanguageModelSession(instructions: Self.instructions)
        let body = """
            \(prompt.map { "Debate topic: \($0)\n\n" } ?? "")\(nameA) said:
            \(a)

            \(nameB) said:
            \(b)
            """
        do {
            let response = try await session.respond(to: body, generating: Verdict.self)
            return .decided(winnerIndex: min(max(response.content.winner, 0), 1),
                            reason: response.content.reason)
        } catch {
            // Surfaced so the real cause (e.g. a guardrail on the topic, or context
            // limits) is visible instead of being silently blamed on "AI is off".
            print("[DebateJudge] respond failed: \(error)")
            return .couldNotJudge("The judge couldn't score the arguments this time.")
        }
    }

    static let instructions = """
        You are an impartial debate judge. Decide which debater made the more persuasive \
        case — stronger arguments, better evidence, and effective rebuttals — based only on \
        what they said, not on delivery, pacing, or audio quality. Pick exactly one winner \
        and give one concise reason that refers to the debaters by the names given.
        """

    static func condense(_ text: String) -> String {
        text.split(separator: " ").prefix(maxWords).joined(separator: " ")
    }
}
