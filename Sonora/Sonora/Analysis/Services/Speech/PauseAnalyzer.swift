//
//  PauseAnalyzer.swift
//  Sonora
//

import Foundation

struct Pause: Hashable {
    /// End of the word before the pause.
    let start: TimeInterval
    /// Start of the word after the pause.
    let end: TimeInterval
    var duration: TimeInterval { end - start }
}

struct PauseAnalyzer {
    /// Silence between two words at least this long counts as a (long) pause worth
    /// flagging. Set at 2s: shorter gaps are normal rhetorical pauses, so flagging them
    /// just floods the feedback screen with moments that aren't actually problems.
    var minimumPause: TimeInterval = 2.0

    /// Gaps longer than this are NOT counted as the speaker's pause. In the two-person
    /// live formats (interview/speech) a clip is trimmed to the user's own turn, but if
    /// that trim falls back to the whole clip — or bleeds by a few seconds at the turn
    /// boundary — the other person's entire speaking stretch shows up as one huge gap
    /// between the user's words. No real within-speech pause runs this long, so capping
    /// here keeps the other speaker's turn (or dead air) from being blamed on the user.
    var maximumPause: TimeInterval = 15.0

    /// Returns every gap between consecutive words in `[minimumPause, maximumPause]`.
    func findPauses(in words: [TranscriptWord]) -> [Pause] {
        zip(words, words.dropFirst()).compactMap { previous, next in
            let gap = next.start - previous.end
            return (minimumPause...maximumPause).contains(gap)
                ? Pause(start: previous.end, end: next.start) : nil
        }
    }

    // Optional: returns just when each pause happened, as (start, end) times in seconds.
    // func findPauseTimestamps(in words: [TranscriptWord]) -> [(start: TimeInterval, end: TimeInterval)] {
    //     findPauses(in: words).map { (start: $0.start, end: $0.end) }
    // }
}
