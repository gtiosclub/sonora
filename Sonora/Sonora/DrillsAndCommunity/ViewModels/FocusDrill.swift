//
//  FocusDrill.swift
//  Sonora
//
//  A quick drill aimed at what the user struggled with in ONE session, offered from
//  "Things to work on" on the session feedback screen. The skill and the exercise come
//  from that session's scores and flagged moments (fillers, rushing, hedging, ...);
//  the prompt is the user's choice (the session's own prompt by default).
//  Deterministic, no LLM.
//

import Foundation

/// The exercise of a focus drill. Each targets one specific habit, so it works with any
/// prompt the user picks.
enum FocusDrillType: String, Codable, CaseIterable, DrillKind {
    // Clarity
    case noFillers
    case steadyPace
    case speakClearly
    // Confidence
    case speakDirectly
    case eyeContact
    // Engagement
    case vocalVariety
    case strongOpening
    // Content
    case pointReasonExample
    case leadWithPoint

    var skill: DrillSkill {
        switch self {
        case .noFillers, .steadyPace, .speakClearly: .clarity
        case .speakDirectly, .eyeContact: .confidence
        case .vocalVariety, .strongOpening: .engagement
        case .pointReasonExample, .leadWithPoint: .content
        }
    }

    var title: String {
        switch self {
        case .noFillers: "Filler-free answer"
        case .steadyPace: "Steady pace"
        case .speakClearly: "Crisp delivery"
        case .speakDirectly: "Say it directly"
        case .eyeContact: "Eye contact"
        case .vocalVariety: "Vocal variety"
        case .strongOpening: "Strong opening"
        case .pointReasonExample: "Point, reason, example"
        case .leadWithPoint: "Lead with your point"
        }
    }

    var icon: String {
        switch self {
        case .noFillers: "text.badge.minus"
        case .steadyPace: "metronome"
        case .speakClearly: "waveform"
        case .speakDirectly: "checkmark.bubble"
        case .eyeContact: "eye"
        case .vocalVariety: "speaker.wave.3"
        case .strongOpening: "sparkles"
        case .pointReasonExample: "list.number"
        case .leadWithPoint: "arrow.up.to.line"
        }
    }

    var instruction: String {
        switch self {
        case .noFillers: "Answer with zero filler words. When you feel an \"um\" coming, pause silently instead."
        case .steadyPace: "Answer at a calm, steady pace, taking a breath after each point."
        case .speakClearly: "Answer slowly enough to finish every word, keeping your volume up to the end of each sentence."
        case .speakDirectly: "Answer without hedging. State each point plainly, with no \"I think\" or \"maybe\"."
        case .eyeContact: "Answer while keeping your eyes on the camera, glancing away for no more than a second."
        case .vocalVariety: "Answer with energy: change your tone and pace to make your key point stand out."
        case .strongOpening: "Open with a hook in your first sentence: a question, a surprising fact, or a quick story."
        case .pointReasonExample: "Make one clear point, give the reason behind it, then back it up with a concrete example."
        case .leadWithPoint: "Say your main point in the first sentence, then spend the rest supporting it."
        }
    }

    /// The exercises for a skill, best first.
    static func options(for skill: DrillSkill) -> [FocusDrillType] {
        allCases.filter { $0.skill == skill }
    }
}

/// One "Things to work on" item: a weak skill from a session, what was noticed, and the
/// drill that targets it.
struct FocusDrill: Identifiable, Hashable {
    let skill: DrillSkill
    /// The skill's score in the session the drill came from. The drill's result is
    /// compared against it.
    let sessionScore: Int
    /// The exercise to start with, picked from what was flagged most.
    let kind: FocusDrillType
    /// Short, specific things noticed in the session ("You said \"um\" 6 times").
    let evidence: [String]
    let mode: Session.Mode

    var id: String { skill.rawValue }

    /// "Do a quick clarity drill"
    var buttonTitle: String { "Do a quick \(skill.displayName.lowercased()) drill" }

    /// The coach's note shown on the drill screen and saved with the drill.
    func coachNote(for kind: FocusDrillType) -> String {
        let noticed = evidence.first.map { "\($0). " } ?? ""
        return "\(noticed)\(kind.instruction)"
    }

    // MARK: - Building from a session

    /// The skills to work on from one session, weakest first: those under 80, at most
    /// two. When every skill is 80+, the weakest one, so there's always something to
    /// sharpen. Content is skipped when it wasn't scored.
    static func recommendations(
        scores: SessionScores,
        findings: [Finding],
        mode: Session.Mode,
        limit: Int = 2
    ) -> [FocusDrill] {
        var scored: [(DrillSkill, Int)] = [
            (.clarity, scores.clarity),
            (.confidence, scores.confidence),
            (.engagement, scores.engagement),
        ]
        if let content = scores.content, content > 0 { scored.append((.content, content)) }
        // Nothing scored yet (still loading / empty report).
        guard scored.contains(where: { $0.1 > 0 }) else { return [] }

        let ranked = scored.sorted { $0.1 < $1.1 }
        let weak = ranked.filter { $0.1 < 80 }
        let picked = weak.isEmpty ? Array(ranked.prefix(1)) : Array(weak.prefix(limit))

        return picked.map { skill, score in
            let relevant = findings.filter { skill.findingKinds.contains($0.resolvedKind) }
            return FocusDrill(
                skill: skill,
                sessionScore: score,
                kind: bestKind(for: skill, findings: relevant),
                evidence: evidence(from: relevant),
                mode: mode
            )
        }
    }

    /// The exercise that targets the habit flagged most for this skill.
    private static func bestKind(for skill: DrillSkill, findings: [Finding]) -> FocusDrillType {
        let counts = Dictionary(grouping: findings, by: \.resolvedKind).mapValues(\.count)
        let top = counts.max { $0.value < $1.value }?.key
        switch skill {
        case .clarity:
            switch top {
            case .filler: return .noFillers
            case .rushed, .pause: return .steadyPace
            case .mumble, .volume: return .speakClearly
            default: return .steadyPace
            }
        case .confidence:
            switch top {
            case .lookAway, .lowEyeContact: return .eyeContact
            default: return .speakDirectly
            }
        case .engagement:
            return .vocalVariety
        case .content:
            return .pointReasonExample
        }
    }

    /// Up to three lines on what was flagged, most frequent first.
    private static func evidence(from findings: [Finding]) -> [String] {
        let grouped = Dictionary(grouping: findings, by: \.resolvedKind)
        let lines: [(count: Int, text: String)] = grouped.compactMap { kind, items in
            guard let text = line(for: kind, items: items) else { return nil }
            return (items.count, text)
        }
        return lines.sorted { $0.count > $1.count }.prefix(3).map(\.text)
    }

    private static func line(for kind: Finding.Kind, items: [Finding]) -> String? {
        let n = items.count
        let first = items.min { $0.start < $1.start }
        switch kind {
        case .filler:
            // The two most used fillers: You said "um" 6 times and "like" 3 times
            let terms = Dictionary(grouping: items.compactMap(\.resolvedTerm), by: { $0.lowercased() })
                .mapValues(\.count)
                .sorted { $0.value > $1.value }
                .prefix(2)
                .map { "\"\($0.key)\" \(times($0.value))" }
            return terms.isEmpty
                ? "You used \(n) filler \(n == 1 ? "word" : "words")"
                : "You said " + terms.joined(separator: " and ")
        case .rushed:
            guard let first else { return nil }
            return n == 1
                ? "You sped up at \(first.start.asClock)"
                : "You rushed \(n) times, starting at \(first.start.asClock)"
        case .pause:
            return "You had \(n) long \(n == 1 ? "pause" : "pauses")"
        case .mumble:
            return "\(n) \(n == 1 ? "stretch was" : "stretches were") hard to hear"
        case .volume:
            return "Your volume dropped \(times(n))"
        case .hedge:
            let terms = Set(items.compactMap { $0.resolvedTerm?.lowercased() }).prefix(2)
                .map { "\"\($0)\"" }
            let examples = terms.isEmpty ? "" : " (\(terms.joined(separator: ", ")))"
            return "You hedged \(times(n))\(examples)"
        case .lookAway:
            return "You looked away from the camera \(times(n))"
        case .lowEyeContact:
            return first?.message ?? "Your eye contact was low"
        case .posture:
            return first?.message ?? "Your posture moved around a lot"
        case .repetition:
            let term = first?.resolvedTerm.map { "\"\($0)\"" } ?? "the same phrases"
            return "You repeated \(term) a lot"
        case .other:
            return nil
        }
    }

    private static func times(_ n: Int) -> String {
        n == 1 ? "once" : n == 2 ? "twice" : "\(n) times"
    }
}

extension DrillSkill {
    /// Name as the drill screens show it.
    var displayName: String { rawValue }

    /// Name as the session feedback's skill breakdown shows it.
    var feedbackName: String {
        switch self {
        case .clarity: "Speaking clarity"
        case .engagement: "Engaging"
        default: rawValue
        }
    }

    /// The flagged moments that count against this skill (see SessionScorer).
    var findingKinds: Set<Finding.Kind> {
        switch self {
        case .clarity: [.filler, .rushed, .pause, .mumble, .volume]
        case .confidence: [.hedge, .lookAway, .lowEyeContact, .posture]
        case .engagement: [.repetition]
        case .content: []
        }
    }
}

// MARK: - Prompt choices

extension Session.Mode {
    /// Prompts the user can drill on instead of the session's own.
    var focusDrillPrompts: [String] {
        switch self {
        case .interview: SessionStructure.interviewQuestions
        case .debate: DebateTopic.allCases.map(\.question)
        case .speech: standaloneDrills.map(\.prompt)
        }
    }
}

extension Session {
    /// The prompt the session was actually run on, tidied. nil when none was saved
    /// (unlike `displayPrompt`, which falls back to a generated title).
    var savedPrompt: String? {
        let saved = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !saved.isEmpty, saved.lowercased() != "unknown" else { return nil }
        return saved.prefix(1).uppercased() + saved.dropFirst()
    }
}
