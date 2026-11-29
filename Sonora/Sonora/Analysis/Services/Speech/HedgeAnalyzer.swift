//
//  HedgeAnalyzer.swift
//  Sonora
//

import Foundation

/// Finds hedging phrases ("I think", "maybe", "kind of", ...) in a transcript.
/// They feed the Confidence score (rate per minute) and become timestamped
/// findings on the feedback / transcript screens.
struct HedgeAnalyzer {

    /// One hedge that was said: the phrase as spoken, and where it starts and ends.
    struct Hedge: Equatable {
        let phrase: String          // e.g. "I think" (original casing, punctuation trimmed)
        let start: TimeInterval
        let end: TimeInterval
    }

    /// The single source of truth for which phrases count as hedges
    /// (lowercase, words separated by single spaces, no punctuation).
    static let hedgePhrases: [String] = [
        "i think", "maybe", "kind of", "sort of", "i guess",
    ]

    /// Words that, right before "kind of" / "sort of", mean the phrase is literal
    /// ("what kind of person", "a sort of fruit") rather than a hedge ("it's kind of good").
    private static let literalKindOfLeaders: Set<String> = [
        "what", "which", "this", "that", "these", "those", "the", "a", "an",
        "any", "some", "every", "same", "different", "one", "another", "no",
    ]

    /// Returns every hedge in the transcript, in order.
    /// Matching is word-by-word, so "maybelline" doesn't count as "maybe"
    /// and "Maybe," still does.
    func findHedges(in words: [TranscriptWord]) -> [Hedge] {
        let tokens = words.map { FillerWordAnalyzer.normalize($0.text) }
        let phrases = Self.hedgePhrases.map { $0.split(separator: " ").map(String.init) }

        var hedges: [Hedge] = []
        var i = 0
        while i < tokens.count {
            // Longest phrase first isn't needed today (no phrase is a prefix of another),
            // but checking in list order keeps it predictable.
            guard let match = phrases.first(where: { Self.matches($0, tokens: tokens, at: i) }) else {
                i += 1
                continue
            }

            let isKindOf = match.count == 2 && match[1] == "of" && (match[0] == "kind" || match[0] == "sort")
            if isKindOf, i > 0, Self.literalKindOfLeaders.contains(tokens[i - 1]) {
                i += 1
                continue
            }

            let spoken = words[i..<i + match.count]
                .map { $0.text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }
                .joined(separator: " ")
            hedges.append(Hedge(phrase: spoken, start: words[i].start, end: words[i + match.count - 1].end))
            i += match.count  // don't double-count overlapping matches
        }
        return hedges
    }

    private static func matches(_ phrase: [String], tokens: [String], at index: Int) -> Bool {
        guard index + phrase.count <= tokens.count else { return false }
        for (offset, word) in phrase.enumerated() where tokens[index + offset] != word {
            return false
        }
        return true
    }
}
