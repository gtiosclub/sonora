//
//  DrillFeedbackView.swift
//  Sonora
//

import SwiftUI

// MARK: - Model

/// Summary shown after a drill is finished, built from the completion `Outcome`.
///
/// It's the drill-scoped cousin of the Analysis session-feedback screen: where a
/// full session reports four skills, findings and a transcript, a drill reports the
/// single skill it worked on, the XP earned and the streak, plus the coach's note.
///
/// Delivery scoring for drill responses isn't built yet, so `skillScore`/`improvement`
/// are nil until that lands (mirrors "Not scored yet" on the session screen).
struct DrillFeedback: Identifiable, Hashable {
    let id = UUID()
    let drillTitle: String      // e.g. "STAR answer"
    let modeTitle: String       // e.g. "Interview"
    let skillName: String       // e.g. "Content"
    let coachNote: String       // the LLM note shown before the drill
    let task: String            // what the drill asked (success criteria)
    let xp: Int
    let streak: Int
    let usedFreeze: Bool
    let alreadyCountedToday: Bool
    /// Score on the practiced skill after the drill (0...100). Nil until drill
    /// responses are recorded and scored.
    let skillScore: Int?
    /// Change on that skill vs before the drill. Nil until scored.
    let improvement: Int?

    var isScored: Bool { skillScore != nil }
}

extension DrillFeedback {
    /// Builds the summary from a finished drill. Everything the screen needs already
    /// lives on the saved `Drill`, so the view stays a pure function of the outcome.
    static func make(from outcome: DrillCompletionService.Outcome) -> DrillFeedback {
        let drill = outcome.drill
        // `results` is empty until a drill response is scored; treat that as "not scored".
        let scored = !drill.results.isEmpty
        return DrillFeedback(
            drillTitle: drill.subSkill,
            modeTitle: drill.mode.title,
            skillName: skillName(for: drill.skill),
            coachNote: drill.summary,
            task: drill.successCriteria,
            xp: outcome.xp,
            streak: outcome.streak.streak,
            usedFreeze: outcome.streak.usedFreeze,
            alreadyCountedToday: outcome.streak.alreadyCountedToday,
            skillScore: scored ? drill.skill.score : nil,
            improvement: scored ? drill.improvement : nil
        )
    }

    /// The practiced skill's display name. Starter drills target no specific skill.
    private static func skillName(for skill: Skill) -> String {
        guard skill.id != "general", !skill.id.isEmpty else { return "your delivery" }
        return skill.id.prefix(1).uppercased() + skill.id.dropFirst()
    }
}

// MARK: - Screen

/// Feedback screen shown after finishing a drill. Styled to match `DrillDetailView`
/// (home palette, white bordered cards, Tuxley), not the Analysis transcript screen.
struct DrillFeedbackView: View {
    let feedback: DrillFeedback
    /// Called when the user is done (e.g. pop back to Home). Runs before `dismiss`.
    var onDone: () -> Void = {}
    /// Optional "Try another drill" action. Hidden when nil.
    var onAnotherDrill: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    private var mood: TuxleyMood {
        guard let improvement = feedback.improvement else { return .happy }
        return improvement >= 0 ? .happy : .thinking
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DrillTopBar(title: "Drill feedback")

                DrillBanner(
                    mood: mood,
                    title: "Drill complete!",
                    message: "\(feedback.modeTitle) · \(feedback.drillTitle)",
                    badge: "+\(feedback.xp) XP"
                )

                rewardCard

                section("What you practiced") { skillCard }
                section("Coach's note") { coachCard }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { actionBar }
    }

    // MARK: Reward

    private var rewardCard: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 8) {
                Text("XP earned")
                    .font(.system(size: 18, weight: .semibold))
                Text(streakText)
                    .font(.system(size: 12))
                    .opacity(0.95)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("+\(feedback.xp)")
                    .font(.system(size: 44, weight: .bold))
                Text("XP")
                    .font(.system(size: 15))
                    .padding(.leading, 2)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(HomeColor.purple, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Earned \(feedback.xp) XP. \(streakText)")
    }

    private var streakText: String {
        if feedback.alreadyCountedToday {
            return "Already counted a drill today — \(feedback.streak)-day streak"
        }
        if feedback.usedFreeze {
            return "Streak saved with a freeze · \(feedback.streak) days"
        }
        if feedback.streak <= 1 {
            return "Streak started — come back tomorrow to keep it going"
        }
        return "\(feedback.streak)-day streak — keep it going!"
    }

    // MARK: Skill

    private var skillCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(feedback.skillName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HomeColor.text)
                Spacer()
                if let improvement = feedback.improvement {
                    Text("\(improvement >= 0 ? "+" : "")\(improvement)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(improvement >= 0 ? Color(hex: 0x6F7F3A) : Color(hex: 0xB07A1A))
                }
            }
            if let score = feedback.skillScore {
                HomeProgressBar(score: score, color: HomeColor.olive)
            } else {
                Text("We'll score your delivery here once drill recordings are analyzed.")
                    .font(.system(size: 13))
                    .foregroundStyle(HomeColor.inactive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .drillCard()
    }

    // MARK: Coach's note

    private var coachCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !feedback.coachNote.isEmpty {
                Text(feedback.coachNote)
                    .font(.system(size: 15))
                    .foregroundStyle(HomeColor.text)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("YOUR TASK")
                    .font(.system(size: 10, weight: .medium))
                    .tracking(0.5)
                    .foregroundStyle(HomeColor.inactive)
                Text(feedback.task)
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .drillCard()
    }

    // MARK: Actions

    private var actionBar: some View {
        VStack(spacing: 10) {
            Button("Done") {
                onDone()
                dismiss()
            }
            .buttonStyle(DrillPrimaryButtonStyle())

            if let onAnotherDrill {
                Button("Try another drill", action: onAnotherDrill)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(HomeColor.background)
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DrillSectionHeader(title)
            content()
        }
    }
}

// MARK: - Sample data + Previews

#if DEBUG
extension DrillFeedback {
    /// Freshly finished, delivery not yet scored (today's reality).
    static let samplePending = DrillFeedback(
        drillTitle: "STAR answer",
        modeTitle: "Interview",
        skillName: "Content",
        coachNote: "Your answer about leading a team jumped around. Restructuring it so the result lands last will make it far stronger.",
        task: "Restructure one of your answers using the STAR method: situation, task, action, result.",
        xp: 125,
        streak: 4,
        usedFreeze: false,
        alreadyCountedToday: false,
        skillScore: nil,
        improvement: nil
    )

    /// What it looks like once drill responses are scored.
    static let sampleScored = DrillFeedback(
        drillTitle: "Pacing and pauses",
        modeTitle: "Presentation",
        skillName: "Clarity",
        coachNote: "You rushed the middle section last time. Slowing down and pausing after each point made it land much better.",
        task: "Deliver a section again at a steady pace, pausing deliberately after key points.",
        xp: 140,
        streak: 7,
        usedFreeze: false,
        alreadyCountedToday: false,
        skillScore: 82,
        improvement: 9
    )
}

#Preview("Not scored yet") {
    NavigationStack {
        DrillFeedbackView(feedback: .samplePending, onAnotherDrill: {})
    }
}

#Preview("Scored") {
    NavigationStack {
        DrillFeedbackView(feedback: .sampleScored, onAnotherDrill: {})
    }
}
#endif
