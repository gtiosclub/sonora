//
//  MomentCoaching.swift
//  Sonora
//
//  Turns a Finding into the "Feedback at this moment" card text: a title, a
//  one-line explanation that quotes the words around it, and a piece of advice.
//  Deterministic templates per finding kind, no LLM.
//

import Foundation

struct MomentCoaching: Equatable {
    let title: String
    let explanation: String
    let advice: String

    init(finding: Finding, words: [TranscriptWord]) {
        let term = finding.resolvedTerm
        let quoted = term.map { "\"\($0)\"" } ?? "this"
        let next = Self.wordAfter(finding, in: words)
        let previous = Self.wordBefore(finding, in: words)

        switch finding.resolvedKind {
        case .filler:
            title = "Filler word: \(quoted)"
            if let next {
                explanation = "\(quoted) appears before \"\(next),\" interrupting the flow of your sentence."
                advice = "Replace \(quoted) with a short silent pause, then continue with \"\(next).\""
            } else {
                explanation = "\(quoted) fills space instead of a pause."
                advice = "Try a short silent pause instead. Silence sounds more confident than a filler."
            }

        case .hedge:
            title = "Hedging: \(quoted)"
            explanation = next.map { "\(quoted) softens your point right before \"\($0).\"" }
                ?? "\(quoted) makes your point sound less certain."
            advice = "Drop \(quoted) and say the point directly. If you're unsure, back it up with a reason instead."

        case .pause:
            title = "Long pause"
            explanation = previous.map { "\(finding.message) after \"\($0).\"" } ?? "\(finding.message)."
            advice = "Pauses work best right after a key point. If you lost your place, glance at your outline and keep going."

        case .rushed:
            title = "Pace too fast"
            explanation = "\(finding.message). Listeners may miss what you're saying."
            advice = "Slow down and take a breath between sentences, especially when giving an example."

        case .mumble:
            title = "Hard to understand"
            explanation = "A few words in a row here were unclear in the recording."
            advice = "Open your mouth a little more and finish the ends of your words."

        case .repetition:
            title = "Repeated phrase"
            explanation = "You said \(quoted) several times in this session."
            advice = "Swap in different wording, or cut the phrase if it isn't adding anything."

        case .lookAway:
            title = "Looked away"
            explanation = "\(finding.message) from the camera."
            advice = "It's fine to check your notes, but come back to the camera within a second or two."

        case .lowEyeContact:
            title = "Low eye contact"
            explanation = "\(finding.message)."
            advice = "Put a sticky note next to your camera as a reminder to look at it."

        case .volume:
            title = "Volume dropped"
            explanation = "Your voice got quieter here."
            advice = "Keep your volume up through the end of each sentence."

        case .posture:
            title = finding.message
            explanation = "Your stance moved around enough to be distracting."
            advice = "Plant your feet shoulder-width apart and keep your shoulders level and still."

        case .other:
            title = finding.message
            explanation = "Something here is worth a second listen."
            advice = "Replay this moment and think about how you'd say it differently."
        }
    }

    // MARK: - Context helpers

    /// First word that starts after the finding ends (skipping the flagged word itself).
    private static func wordAfter(_ finding: Finding, in words: [TranscriptWord]) -> String? {
        let end = finding.start + max(finding.duration, 0.01)
        return words.first { $0.start >= end }.map { clean($0.text) }
    }

    /// Last word that ends at or before the finding starts.
    private static func wordBefore(_ finding: Finding, in words: [TranscriptWord]) -> String? {
        words.last { $0.end <= finding.start + 0.01 }.map { clean($0.text) }
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }
}
