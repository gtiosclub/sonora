//
//  DrillFeedbackView.swift
//  Sonora
//

import SwiftUI

// MARK: - Model

/// Summary shown after a drill is finished, built from the completion `Outcome`.
///
/// It's the drill-scoped cousin of the Analysis session-feedback screen: one score
/// for the drill, a short per-aspect breakdown (pace, filler words, clarity…), and
/// the streak. Drill-response scoring isn't built yet, so `score`/`metrics` fall back
/// to a "not scored yet" state until that lands.
struct DrillFeedback: Identifiable, Hashable {
    let id = UUID()
    let drillTitle: String          // e.g. "Cut the Filler Words"
    /// Overall drill score, 0...100. Nil until drill responses are scored.
    let score: Int?
    /// Short line beside the score, e.g. "Nice progress!".
    let encouragement: String
    /// The user's initial for the avatar badge. Nil hides it.
    let userInitial: String?
    /// Per-aspect rows under the score. Empty until drill responses are scored.
    let metrics: [DrillMetricRow]
    let streak: Int
    /// Drills finished today, for the daily-goal line. Nil hides that line.
    let dailyGoalCompleted: Int?
    let dailyGoalTarget: Int
}

/// One aspect row in the score card: a name, a short verdict, and a bar.
struct DrillMetricRow: Identifiable, Hashable {
    let id = UUID()
    let name: String        // "Pace"
    let detail: String      // "A little fast · 158 wpm"
    let progress: Double    // 0...1
    let tone: Tone

    /// Good aspects use the olive bar; ones to work on use the warm orange.
    enum Tone: Hashable { case good, warn }
}

extension DrillFeedback {
    /// Builds the summary from a finished drill. Everything the screen needs already
    /// lives on the saved `Drill`, so the view stays a pure function of the outcome.
    static func make(
        from outcome: DrillCompletionService.Outcome,
        userInitial: String? = nil,
        dailyGoalCompleted: Int? = nil,
        dailyGoalTarget: Int = StreakService.dailyGoalDrills
    ) -> DrillFeedback {
        let drill = outcome.drill
        // `results` is empty until a drill response is scored; treat that as "not scored".
        let scored = !drill.results.isEmpty
        return DrillFeedback(
            drillTitle: drill.subSkill,
            score: scored ? drill.skill.score : nil,
            encouragement: encouragement(scored: scored, improvement: drill.improvement),
            userInitial: userInitial,
            metrics: [],   // drill-response metrics aren't produced yet
            streak: outcome.streak.streak,
            dailyGoalCompleted: dailyGoalCompleted,
            dailyGoalTarget: dailyGoalTarget
        )
    }

    private static func encouragement(scored: Bool, improvement: Int) -> String {
        guard scored else { return "Drill saved!" }
        if improvement > 0 { return "Nice progress!" }
        if improvement < 0 { return "Keep practicing" }
        return "Keep it up!"
    }
}

// MARK: - Screen

/// Feedback screen shown after finishing a drill. Styled to match the home/drill
/// screens (home palette, Tuxley, soft cards), not the Analysis transcript screen.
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

    @Environment(\.dismiss) private var dismiss

    private var scoreText: String { feedback.score.map(String.init) ?? "—" }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                topBar
                hero
                scoreCard
                streakPill
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { actionBar }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack {
            Button {
                onBack()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HomeColor.inactive)
            }
            Spacer()
            Text("Practice Drills")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HomeColor.purple)
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 10) {
            Tuxley(mood: .happy)
                .frame(width: 96, height: 104)
                .accessibilityHidden(true)
            Text("Drill complete!")
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(HomeColor.text)
            Text(feedback.drillTitle)
                .font(.system(size: 15))
                .foregroundStyle(HomeColor.inactive)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: Score card

    private var scoreCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your score")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(scoreText)
                            .font(.system(size: 46, weight: .heavy))
                            .foregroundStyle(HomeColor.text)
                        Text("/100")
                            .font(.system(size: 16))
                            .foregroundStyle(HomeColor.inactive)
                    }
                }
                Spacer(minLength: 8)
                if let initial = feedback.userInitial {
                    avatar(initial)
                }
                Text(feedback.encouragement)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(HomeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if feedback.metrics.isEmpty {
                Text("We'll break down your pace, filler words and clarity here once drill recordings are analyzed.")
                    .font(.system(size: 13))
                    .foregroundStyle(HomeColor.inactive)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 16) {
                    ForEach(feedback.metrics) { metricRow($0) }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.yellow.opacity(0.6), in: RoundedRectangle(cornerRadius: 22))
    }

    private func metricRow(_ row: DrillMetricRow) -> some View {
        let color = row.tone == .warn ? HomeColor.orange : HomeColor.olive
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HomeColor.text)
                Spacer()
                Text(row.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(row.tone == .warn ? HomeColor.orange : HomeColor.inactive)
                    .multilineTextAlignment(.trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HomeColor.lavender.opacity(0.7))
                    Capsule().fill(color)
                        .frame(width: geo.size.width * max(0, min(row.progress, 1)))
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .combine)
    }

    private func avatar(_ initial: String) -> some View {
        Text(initial)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(HomeColor.purple, in: Circle())
            .accessibilityHidden(true)
    }

    // MARK: Streak

    private var streakPill: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 16, weight: .bold))
                Text("\(feedback.streak)")
                    .font(.system(size: 16, weight: .bold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(feedback.streak)-day streak. Keep it going!")
                    .font(.system(size: 14, weight: .semibold))
                if let done = feedback.dailyGoalCompleted {
                    Text("Daily goal: \(min(done, feedback.dailyGoalTarget)) of \(feedback.dailyGoalTarget) drill\(feedback.dailyGoalTarget == 1 ? "" : "s") complete")
                        .font(.system(size: 12))
                        .opacity(0.9)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HomeColor.olive, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private var actionBar: some View {
        VStack(spacing: 10) {
            Button {
                onNextDrill()
                dismiss()
            } label: {
                Text("Next recommended drill")
            }
            .buttonStyle(OrangePrimaryButtonStyle())

            HStack(spacing: 12) {
                Button {
                    onRetry()
                    dismiss()
                } label: {
                    Text("Retry").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryDrillButtonStyle())

                Button {
                    onBackToLibrary()
                    dismiss()
                } label: {
                    Text("Back to library").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryDrillButtonStyle())
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(HomeColor.background)
    }
}

// MARK: - Button styles

/// Full-width primary action in the app's orange (the "next drill" CTA).
private struct OrangePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(HomeColor.orange, in: RoundedRectangle(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// White bordered secondary action (Retry / Back to library).
private struct SecondaryDrillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(HomeColor.text)
            .padding(.vertical, 14)
            .background(.white, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

// MARK: - Sample data + Previews

#if DEBUG
extension DrillFeedback {
    /// Fully scored, matching the Figma mockup.
    static let sampleScored = DrillFeedback(
        drillTitle: "Cut the Filler Words",
        score: 82,
        encouragement: "Nice progress!",
        userInitial: "R",
        metrics: [
            DrillMetricRow(name: "Pace", detail: "A little fast · 158 wpm", progress: 0.62, tone: .warn),
            DrillMetricRow(name: "Filler words", detail: "3 detected · down from 7", progress: 0.75, tone: .good),
            DrillMetricRow(name: "Clarity", detail: "Clear, focused ideas", progress: 0.85, tone: .good),
        ],
        streak: 7,
        dailyGoalCompleted: 2,
        dailyGoalTarget: 3
    )

    /// Freshly finished, delivery not yet scored (today's reality).
    static let samplePending = DrillFeedback(
        drillTitle: "STAR answer",
        score: nil,
        encouragement: "Drill saved!",
        userInitial: "R",
        metrics: [],
        streak: 4,
        dailyGoalCompleted: nil,
        dailyGoalTarget: 3
    )
}

#Preview("Scored") {
    NavigationStack {
        DrillFeedbackView(feedback: .sampleScored)
    }
}

#Preview("Not scored yet") {
    NavigationStack {
        DrillFeedbackView(feedback: .samplePending)
    }
}
#endif
