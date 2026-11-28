//
//  StarterDrills.swift
//  Sonora
//

import Foundation

/// A fixed drill for users who haven't completed a session in a mode yet.
/// Unlike generated drills, it doesn't need a past session or the OpenAI call.
struct StarterDrill: Identifiable {
    let id: String
    let mode: Session.Mode
    let drill: any DrillKind
    /// What to talk about, shown under the drill's title.
    let prompt: String
    /// The coach's note: how to do the drill.
    let coachNote: String
}

extension Session.Mode {
    /// Drill types that work without a past session to look back on.
    var starterDrills: [StarterDrill] {
        switch self {
        case .debate:
            [
                StarterDrill(
                    id: "debate-opening",
                    mode: self,
                    drill: DrillTaskType.openingStatement,
                    prompt: DebateTopic.fourDayWorkweek.question,
                    coachNote: "Pick a side and open in under two minutes: state your position, then preview the two or three points you'll make."
                ),
                StarterDrill(
                    id: "debate-new-argument",
                    mode: self,
                    drill: DrillTaskType.newArgument,
                    prompt: DebateTopic.socialMedia.question,
                    coachNote: "Pick a side and build one argument: make a clear claim, give your reason, and back it with an example."
                ),
                StarterDrill(
                    id: "debate-cross-examination",
                    mode: self,
                    drill: DrillTaskType.crossExamination,
                    prompt: DebateTopic.renewableEnergy.question,
                    coachNote: "Imagine the other side just made their case. Ask three pointed questions that target its weakest part."
                ),
            ]
        case .interview:
            [
                StarterDrill(
                    id: "interview-about-yourself",
                    mode: self,
                    drill: InterviewDrillType.tellMeAboutYourself,
                    prompt: "Tell me about yourself.",
                    coachNote: "Give a 60-second answer: who you are now, one experience that shaped you, and what you want next."
                ),
                StarterDrill(
                    id: "interview-star",
                    mode: self,
                    drill: InterviewDrillType.starStructure,
                    prompt: "Tell me about a time you solved a hard problem.",
                    coachNote: "Answer with the STAR method: the situation, your task, the action you took, and the result."
                ),
                StarterDrill(
                    id: "interview-weakness",
                    mode: self,
                    drill: InterviewDrillType.weaknessQuestion,
                    prompt: "What's your biggest weakness?",
                    coachNote: "Name a real weakness, give an example of it, and explain what you're doing to improve."
                ),
            ]
        case .speech:
            [
                StarterDrill(
                    id: "presentation-hook",
                    mode: self,
                    drill: PresentationDrillType.openingHook,
                    prompt: "Introduce a hobby you love to someone who's never tried it.",
                    coachNote: "Spend your first 20 seconds on a hook: a question, a surprising fact, or a short story."
                ),
                StarterDrill(
                    id: "presentation-pacing",
                    mode: self,
                    drill: PresentationDrillType.pacing,
                    prompt: "Explain how to make your favorite meal.",
                    coachNote: "Walk through it at a steady pace, pausing for a beat after each step."
                ),
                StarterDrill(
                    id: "presentation-vocal-variety",
                    mode: self,
                    drill: PresentationDrillType.vocalVariety,
                    prompt: "Describe the best trip you've taken.",
                    coachNote: "Change your tone and volume to make the most exciting moment stand out."
                ),
            ]
        }
    }

    /// Every drill in this mode that works without a past session: the starter drills
    /// plus a solo version of the remaining drill types. Used by the drill library.
    var standaloneDrills: [StarterDrill] {
        let more: [StarterDrill] = switch self {
        case .debate:
            [
                StarterDrill(
                    id: "debate-closing",
                    mode: self,
                    drill: DrillTaskType.closingStatement,
                    prompt: DebateTopic.schoolUniforms.question,
                    coachNote: "Pick a side and sum up why you're right in under two minutes. End on your strongest point."
                ),
            ]
        case .interview:
            [
                StarterDrill(
                    id: "interview-questions-for-them",
                    mode: self,
                    drill: InterviewDrillType.questionsForInterviewer,
                    prompt: "Do you have any questions for us?",
                    coachNote: "Ask two or three thoughtful questions about the team, the work, or how success is measured."
                ),
            ]
        case .speech:
            [
                StarterDrill(
                    id: "presentation-transitions",
                    mode: self,
                    drill: PresentationDrillType.transitions,
                    prompt: "Share three things you'd change about your school or workplace.",
                    coachNote: "Link each point to the next with a clear transition, like \"That leads to...\" or \"On top of that...\""
                ),
                StarterDrill(
                    id: "presentation-closing",
                    mode: self,
                    drill: PresentationDrillType.closingSummary,
                    prompt: "Wrap up a short talk on why sleep matters.",
                    coachNote: "Finish in 30 seconds: restate your main message and the one thing you want people to remember."
                ),
                StarterDrill(
                    id: "presentation-body-language",
                    mode: self,
                    drill: PresentationDrillType.bodyLanguage,
                    prompt: "Introduce yourself to a new team.",
                    coachNote: "Keep steady eye contact with the camera and an open, still posture the whole time."
                ),
            ]
        }
        return starterDrills + more
    }
}
