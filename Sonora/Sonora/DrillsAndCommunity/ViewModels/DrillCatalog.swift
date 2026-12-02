//
//  DrillCatalog.swift
//  Sonora
//

import Foundation

/// The four skills sessions are scored on (SessionSkillScore / SkillProfile).
/// The drill library groups drills by these; drill generation is unchanged.
enum DrillSkill: String, CaseIterable, Identifiable {
    case content = "Content"
    case clarity = "Clarity"
    case confidence = "Confidence"
    case engagement = "Engagement"

    var id: String { rawValue }

    /// What the skill covers, following SessionScorer's rubric.
    var blurb: String {
        switch self {
        case .content: "What you say: arguments, examples and structure"
        case .clarity: "Filler words, pace and a clear order"
        case .confidence: "Eye contact, posture and answering without hedging"
        case .engagement: "Hooks, vocal variety and keeping people interested"
        }
    }

    /// The user's weakest skill, from their SkillProfile scores.
    static func weakest(in profile: SkillProfile) -> DrillSkill {
        ranked(in: profile).first ?? .content
    }

    /// The four skills from weakest to strongest, by the user's SkillProfile scores.
    /// Content goes last while nothing has scored it (its value is a placeholder).
    static func ranked(in profile: SkillProfile) -> [DrillSkill] {
        ranked([
            (.content, (profile.contentScored ?? true) ? profile.content.score : nil),
            (.clarity, profile.clarity.score),
            (.confidence, profile.confidence.score),
            (.engagement, profile.engaging.score),
        ])
    }

    /// The four skills from weakest to strongest, by one session's scores.
    /// Content saved as 0 wasn't scored, so it goes last.
    static func ranked(in score: SessionSkillScore) -> [DrillSkill] {
        ranked([
            (.content, score.content.score > 0 ? score.content.score : nil),
            (.clarity, score.clarity.score),
            (.confidence, score.confidence.score),
            (.engagement, score.engagement.score),
        ])
    }

    /// Scored skills lowest first, then unscored ones.
    private static func ranked(_ scores: [(DrillSkill, Int?)]) -> [DrillSkill] {
        scores.sorted { ($0.1 ?? .max) < ($1.1 ?? .max) }.map(\.0)
    }
}

// Which skill each drill type mainly works on. UI metadata only.
extension DrillTaskType {
    var skill: DrillSkill {
        switch self {
        case .rebuttal, .analyzeSession, .newArgument, .argueOtherSide: .content
        case .openingStatement, .closingStatement: .clarity
        case .crossExamination: .engagement
        }
    }
}

extension InterviewDrillType {
    var skill: DrillSkill {
        switch self {
        case .starStructure, .tellMeAboutYourself: .content
        case .conciseAnswer: .clarity
        case .followUpQuestion, .weaknessQuestion: .confidence
        case .questionsForInterviewer: .engagement
        }
    }
}

extension PresentationDrillType {
    var skill: DrillSkill {
        switch self {
        case .transitions, .pacing, .closingSummary: .clarity
        case .bodyLanguage: .confidence
        case .openingHook, .vocalVariety: .engagement
        }
    }
}

/// One drill type in one mode, as the library lists it.
struct CatalogDrill: Identifiable {
    let mode: Session.Mode
    let kind: any DrillKind
    let skill: DrillSkill
    /// A solo version with its own prompt. nil = the drill works on a past session
    /// (e.g. "rebuttal" needs the other side's arguments).
    let standalone: StarterDrill?

    var id: String { DrillCatalog.id(mode: mode, kind: kind.rawValue) }
    var needsSession: Bool { standalone == nil }
}

enum DrillCatalog {
    static let modes: [Session.Mode] = [.debate, .interview, .speech]

    static func id(mode: Session.Mode, kind: String) -> String { "\(mode.rawValue)-\(kind)" }

    /// Every drill type in every mode, in a stable order.
    static let all: [CatalogDrill] = modes.flatMap { mode in
        let standalone = mode.standaloneDrills
        return mode.drillOptions.map { kind in
            CatalogDrill(
                mode: mode,
                kind: kind,
                skill: skill(of: kind),
                standalone: standalone.first { $0.drill.rawValue == kind.rawValue }
            )
        }
    }

    static func drills(for skill: DrillSkill) -> [CatalogDrill] {
        all.filter { $0.skill == skill }
    }

    /// The solo drills for a skill: what "Get a different drill" cycles through.
    static func standaloneDrills(for skill: DrillSkill) -> [StarterDrill] {
        drills(for: skill).compactMap(\.standalone)
    }

    static func skill(of kind: any DrillKind) -> DrillSkill {
        switch kind {
        case let debate as DrillTaskType: debate.skill
        case let interview as InterviewDrillType: interview.skill
        case let presentation as PresentationDrillType: presentation.skill
        case let focus as FocusDrillType: focus.skill
        default: .content
        }
    }
}
