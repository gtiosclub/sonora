//
//  DrillFeedbackView.swift
//  Sonora
//

import SwiftUI

// MARK: - Model

/// Summary shown after a drill is finished, built from the completion `Outcome`.
/// Laid out like the session feedback screen (SessionFeedbackView): header, overall
/// score card, skill breakdown, then a compact rewards row.
struct DrillFeedback: Identifiable, Hashable {
    let id = UUID()
    let drillTitle: String              // e.g. "STAR answer"
    let modeTitle: String               // "Interview"
    let duration: String                // "1 min 12 sec"
    /// The drilled skill's score on the response, 0...100. Nil = not scored.
    let score: Int?
    /// The skill the drill targeted ("Clarity"). Nil for a starter drill.
    let focusSkill: String?
    /// Points gained on the focus skill vs the source session. Nil = nothing to compare to.
    let improvement: Int?
    /// All four skills of the recorded response. Empty = not scored.
    let skills: [DrillSkillScore]
    let xp: Int
    let streak: Int
    let dailyGoalMet: Bool
    /// AI coaching summary, shown as written feedback. Empty = nothing to show.
    var summary: String = ""
}

/// One row in the skill breakdown.
struct DrillSkillScore: Identifiable, Hashable {
    var id: String { name }
    let name: String
    /// 0...100, nil = this skill wasn't scored (e.g. Content).
    let score: Int?
    let isFocus: Bool
}

extension DrillFeedback {
    /// Builds the summary from a finished drill. Everything lives on the saved `Drill`,
    /// so the view stays a pure function of the outcome.
    static func make(
        from outcome: DrillCompletionService.Outcome,
        dailyGoalMet: Bool = true
    ) -> DrillFeedback {
        make(from: outcome.drill, xp: outcome.xp, streak: outcome.streak.streak, dailyGoalMet: dailyGoalMet)
    }

    /// From a saved drill (e.g. Past drills, where there's no completion outcome).
    static func make(from drill: Drill, xp: Int, streak: Int = 0, dailyGoalMet: Bool = false) -> DrillFeedback {
        let scored = drill.scores != nil || !drill.results.isEmpty
        // "general" is the starter-drill placeholder skill (no source session).
        let focus = drill.skill.id == "general" ? nil : drill.skill.id.capitalized
        let skills: [DrillSkillScore] = drill.scores.map { s in
            [
                DrillSkillScore(name: "Clarity", score: s.clarity, isFocus: focus == "Clarity"),
                DrillSkillScore(name: "Confidence", score: s.confidence, isFocus: focus == "Confidence"),
                DrillSkillScore(name: "Engagement", score: s.engagement, isFocus: focus == "Engagement" || focus == "Engaging"),
                DrillSkillScore(name: "Content", score: s.content, isFocus: focus == "Content"),
            ]
        } ?? []

        return DrillFeedback(
            drillTitle: drill.subSkill,
            modeTitle: drill.mode.title,
            duration: durationText(drill.duration),
            score: scored ? drill.skill.score : nil,
            focusSkill: focus,
            // Focus drills always compare to the session they came from, even when it
            // couldn't be attached to the drill.
            improvement: (drill.sourceSession == nil && drill.difficulty != "focus") ? nil : drill.improvement,
            skills: skills,
            xp: xp,
            streak: streak,
            dailyGoalMet: dailyGoalMet,
            summary: scored ? drill.summary : ""
        )
    }

    private static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        guard total > 0 else { return "Drill" }
        return total < 60 ? "\(total) sec" : "\(total / 60) min \(total % 60) sec"
    }
}

// MARK: - Screen

/// Feedback screen shown after finishing a drill, styled like the session feedback screen.
struct DrillFeedbackView: View {
    let feedback: DrillFeedback
    /// Back chevron. Runs before `dismiss`.
    var onBack: () -> Void = {}
    /// Primary action: move on to the next recommended drill.
    var onNextDrill: () -> Void = {}
    /// Retry the same drill.
    var onRetry: () -> Void = {}
    /// Leave the flow, back to the drill library.
    var onBackToLibrary: () -> Void = {}
    /// Label of the "leave the flow" button (e.g. "Back to feedback" for a drill
    /// opened from a session's feedback).
    var backToLibraryTitle = "Back to library"

    @Environment(\.dismiss) private var dismiss
    /// Collapses a long coaching summary to a few lines until the reader expands it.
    @State private var summaryExpanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                FeedbackHeader(
                    title: "Drill Feedback",
                    subtitle: "\(feedback.drillTitle) · \(feedback.duration)",
                    backTitle: "Drill",
                    mascotAsset: "TuxleyHappy"
                )
                DrillScoreCard(feedback: feedback)
                section("Skill Breakdown") { DrillSkillBreakdown(skills: feedback.skills) }
                if !feedback.summary.isEmpty {
                    section("Feedback") { feedbackSummaryCard }
                }
                section("Rewards") { rewardsRow }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(FeedbackColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { actionBar }
    }

    // MARK: Feedback summary

    private var feedbackSummaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(feedback.summary)
                .font(.system(size: 14))
                .foregroundStyle(FeedbackColor.plum)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(summaryExpanded ? nil : 4)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isSummaryLong {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                } label: {
                    Text(summaryExpanded ? "Show less" : "Read more")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FeedbackColor.orange)
                }
                .buttonStyle(.plain)
                .accessibilityHint(summaryExpanded ? "Collapses the feedback" : "Shows the full feedback")
            }
        }
        .feedbackCard()
    }

    /// Only long summaries get a Read more / Show less toggle.
    private var isSummaryLong: Bool { feedback.summary.count > 220 }

    // MARK: Rewards

    private var rewardsRow: some View {
        HStack(spacing: 10) {
            rewardChip(icon: "star.fill", value: "+\(feedback.xp)", label: "XP", tint: FeedbackColor.olive)
            rewardChip(icon: "flame.fill", value: "\(feedback.streak)", label: "day streak", tint: FeedbackColor.orange)
            rewardChip(icon: feedback.dailyGoalMet ? "checkmark.circle.fill" : "circle",
                       value: feedback.dailyGoalMet ? "Done" : "—", label: "daily goal", tint: FeedbackColor.plum)
        }
    }

    private func rewardChip(icon: String, value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(FeedbackColor.plum)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(FeedbackColor.plumSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassCard(cornerRadius: 16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private var actionBar: some View {
        VStack(spacing: 12) {
            Button("Next drill") {
                onNextDrill()
                dismiss()
            }
            .buttonStyle(FeedbackPrimaryButtonStyle())

            HStack(spacing: 28) {
                Button("Retry") {
                    onRetry()
                    dismiss()
                }
                Button(backToLibraryTitle) {
                    onBackToLibrary()
                    dismiss()
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(FeedbackColor.plum)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [FeedbackColor.background.opacity(0), FeedbackColor.background],
                           startPoint: .top, endPoint: .center)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FeedbackSectionTitle(title)
            content()
        }
    }
}

// MARK: - Shared pieces (also used by Past drills)

/// The green score card at the top, like the session feedback screen's overall card.
struct DrillScoreCard: View {
    let feedback: DrillFeedback

    var body: some View { overallCard }

    private var overallCard: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 8) {
                Text(feedback.focusSkill.map { "\($0) Score" } ?? "Drill Score")
                    .font(.system(size: 18, weight: .semibold))
                Text(comparisonText)
                    .font(.system(size: 12))
                    .opacity(0.95)
            }
            Spacer(minLength: 12)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(feedback.score.map(String.init) ?? "—")
                    .font(.system(size: 48, weight: .bold))
                Text("/100")
                    .font(.system(size: 15))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 20, tint: FeedbackColor.olive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Score \(feedback.score.map(String.init) ?? "not available") out of 100. \(comparisonText)")
    }

    private var comparisonText: String {
        guard feedback.score != nil else { return "This drill wasn't scored" }
        guard let change = feedback.improvement, let skill = feedback.focusSkill?.lowercased() else {
            return "Your first try at this drill"
        }
        if change > 0 { return "↑ \(change) points on \(skill) vs your session" }
        if change < 0 { return "↓ \(-change) points on \(skill) vs your session" }
        return "Same \(skill) score as your session"
    }

}

/// Skill bars for the four skills, with the drill's focus skill tagged.
struct DrillSkillBreakdown: View {
    let skills: [DrillSkillScore]

    var body: some View { skillCard }

    private var skillCard: some View {
        VStack(spacing: 18) {
            if skills.isEmpty {
                Text("No skill breakdown for this drill.")
                    .font(.system(size: 14))
                    .foregroundStyle(FeedbackColor.plumSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(skills) { skill in
                skillRow(skill)
            }
        }
        .feedbackCard()
    }

    private func skillRow(_ skill: DrillSkillScore) -> some View {
        let good = (skill.score ?? 0) >= 70
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(skill.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FeedbackColor.plum)
                if skill.isFocus {
                    Text("Focus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FeedbackColor.plum)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(FeedbackColor.lavenderLight, in: Capsule())
                }
                Spacer()
                Text(skill.score.map(String.init) ?? "Not scored yet")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(skill.score == nil ? FeedbackColor.plumSecondary
                                     : good ? FeedbackColor.oliveText : FeedbackColor.rustText)
            }
            FeedbackBar(progress: Double(skill.score ?? 0) / 100,
                        color: good ? FeedbackColor.olive : FeedbackColor.yellow)
        }
        .accessibilityElement(children: .combine)
    }

}

// MARK: - Sample data + Previews

#if DEBUG
extension DrillFeedback {
    /// Drill made from a past session, with a focus skill to compare.
    static let sampleScored = DrillFeedback(
        drillTitle: "STAR answer",
        modeTitle: "Interview",
        duration: "1 min 12 sec",
        score: 78,
        focusSkill: "Content",
        improvement: 9,
        skills: [
            DrillSkillScore(name: "Clarity", score: 82, isFocus: false),
            DrillSkillScore(name: "Confidence", score: 64, isFocus: false),
            DrillSkillScore(name: "Engagement", score: 71, isFocus: false),
            DrillSkillScore(name: "Content", score: 78, isFocus: true),
        ],
        xp: 136,
        streak: 4,
        dailyGoalMet: true
    )

    /// Starter drill (no session to compare to).
    static let sampleStarter = DrillFeedback(
        drillTitle: "Closing statement",
        modeTitle: "Debate",
        duration: "48 sec",
        score: 66,
        focusSkill: nil,
        improvement: nil,
        skills: [
            DrillSkillScore(name: "Clarity", score: 66, isFocus: false),
            DrillSkillScore(name: "Confidence", score: 58, isFocus: false),
            DrillSkillScore(name: "Engagement", score: 74, isFocus: false),
            DrillSkillScore(name: "Content", score: nil, isFocus: false),
        ],
        xp: 125,
        streak: 1,
        dailyGoalMet: true
    )
}

#Preview("From a session") {
    NavigationStack {
        DrillFeedbackView(feedback: .sampleScored)
    }
}

#Preview("Starter drill") {
    NavigationStack {
        DrillFeedbackView(feedback: .sampleStarter)
    }
}
#endif
