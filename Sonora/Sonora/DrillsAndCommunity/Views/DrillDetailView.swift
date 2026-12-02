//
//  DrillDetailView.swift
//  Sonora
//
//  Created by Eshaan Dixit on 10/13/26.
//

import SwiftUI

struct DrillDetailView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

    /// The past session the drill came from. nil for a starter drill.
    let session: Session?
    /// Audio only or video. Picked on this screen, before recording.
    @State private var responseMode: DrillResponseMode
    /// Solo drills "Get a different drill" cycles through when there's no session
    /// (the mode's starter drills, or a skill's drills in the library).
    private let alternatives: [StarterDrill]
    /// "Back to library" on the feedback screen. nil = go back to the screen that
    /// opened this drill.
    private let onBackToLibrary: (() -> Void)?
    /// Set for a drill opened from "Things to work on" on a session's feedback: it
    /// targets that session's weak skill, and the user picks the prompt.
    private let focus: FocusDrill?
    /// Shown in place of the session's title (used for the demo drill).
    private let topicOverride: String?
    /// Skill shown as the weak bar under "From that …" in place of the session's
    /// weakest (used for the demo drill), by name, e.g. "Confidence".
    private let weakSkillOverride: String?
    @State private var showPromptPicker = false

    // The drill on screen. "Get a different drill" replaces these.
    @State private var drill: any DrillKind
    @State private var drillText: String
    /// What to talk about when there's no session (a starter drill's prompt).
    @State private var prompt: String?
    /// Mode of the solo drill on screen. Can change when cycling through a skill's drills.
    @State private var starterMode: Session.Mode?
    /// rawValues of every drill shown on this screen, so a new one is never a repeat.
    @State private var shownDrills: Set<String>
    @State private var isFindingAnother = false
    /// The drill being recorded; shows the recording screen. Captured when the
    /// recorder opens, so a drill that finishes loading later can't replace it.
    /// The drill is only completed from there, after a real response was recorded
    /// and analyzed.
    @State private var recorderRequest: DrillRecordingRequest?
    /// "Retry" on the feedback screen: open the recorder again once back here.
    @State private var retryPending = false
    /// The finished drill's feedback, held until the recording screen has closed.
    @State private var pendingFeedback: DrillFeedback?
    /// Set when a drill is finished; pushes the feedback screen.
    @State private var feedback: DrillFeedback?
    /// Badge just earned (shown between recording and feedback).
    @State private var unlockedBadge: AchievementDefinition?
    @State private var unlockedBadgeXP: Int = 0

    init(
        session: Session? = nil,
        prompt: String? = nil,
        starterMode: Session.Mode? = nil,
        alternatives: [StarterDrill]? = nil,
        responseMode: DrillResponseMode,
        drill: any DrillKind,
        drillText: String,
        focus: FocusDrill? = nil,
        topicOverride: String? = nil,
        weakSkillOverride: String? = nil,
        onBackToLibrary: (() -> Void)? = nil
    ) {
        self.session = session
        self.focus = focus
        self.topicOverride = topicOverride
        self.weakSkillOverride = weakSkillOverride
        self.onBackToLibrary = onBackToLibrary
        _starterMode = State(initialValue: starterMode)
        self.alternatives = alternatives ?? starterMode?.starterDrills ?? []
        _responseMode = State(initialValue: responseMode)
        _drill = State(initialValue: drill)
        _drillText = State(initialValue: drillText)
        _prompt = State(initialValue: prompt)
        _shownDrills = State(initialValue: [drill.rawValue])
    }

    /// A focus drill for one of a session's weak skills. Starts on the session's own
    /// prompt when it has one, else a suggested prompt for the mode.
    init(focus: FocusDrill, session: Session?, responseMode: DrillResponseMode = .audio,
         onBackToLibrary: (() -> Void)? = nil) {
        let prompt = session?.savedPrompt ?? focus.mode.focusDrillPrompts.randomElement()
        self.init(
            session: session,
            prompt: prompt,
            starterMode: focus.mode,
            alternatives: [],
            responseMode: responseMode,
            drill: focus.kind,
            drillText: focus.coachNote(for: focus.kind),
            focus: focus,
            onBackToLibrary: onBackToLibrary
        )
    }

    /// What to talk about: the prompt the user picked for a focus drill, else the
    /// session's prompt, else a starter drill's.
    private var topic: String? {
        if let topicOverride { return topicOverride }
        return focus != nil ? prompt : (session?.displayPrompt ?? prompt)
    }

    /// The drill itself, front and center: what to do (large), then what to talk
    /// about. The drill type and skill are a small label above.
    private var taskCard: some View {
        VStack(alignment: .center, spacing: 14) {
            Label("\(drill.title) · \(DrillCatalog.skill(of: drill).rawValue)", systemImage: drill.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HomeColor.purple.opacity(0.75))

            Text(drill.instruction)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(HomeColor.purple)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if focus != nil {
                focusPromptBox
            } else if let topic, !topic.isEmpty {
                VStack(alignment: .center, spacing: 4) {
                    Text(session == nil ? "TOPIC" : "BASED ON YOUR \(session!.mode.title.uppercased())")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(HomeColor.purple.opacity(0.6))
                    Text(topic)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .center)
                .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .center)
        .glassCard(cornerRadius: 22, tint: HomeColor.lavender)
    }

    /// The prompt of a focus drill, with a way to pick a different one.
    private var focusPromptBox: some View {
        let isSessionPrompt = prompt != nil && prompt == session?.savedPrompt
        return VStack(alignment: .center, spacing: 6) {
            Text(isSessionPrompt ? "SAME PROMPT AS YOUR \(focus!.mode.title.uppercased())" : "YOUR PROMPT")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(HomeColor.purple.opacity(0.6))
            Text(topic?.isEmpty == false ? topic! : "Pick something to talk about")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(HomeColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showPromptPicker = true
            } label: {
                Label("Change prompt", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
            }
            .padding(.top, 2)
            .disabled(isFindingAnother)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
    }

    /// What was noticed in the session, then how this drill fixes it.
    private func focusCard(_ focus: FocusDrill) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("What we noticed", systemImage: "scope")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(HomeColor.purple)
            if focus.evidence.isEmpty {
                Text("\(focus.skill.displayName) was your lowest score in that \(focus.mode.title.lowercased()).")
                    .font(.system(size: 15))
                    .foregroundStyle(HomeColor.text)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(focus.evidence, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(HomeColor.purple)
                            Text(line)
                                .font(.system(size: 15))
                                .foregroundStyle(HomeColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            DrillSkillBar(name: "\(focus.skill.displayName) in that \(focus.mode.title.lowercased())",
                          score: focus.sessionScore, isWeak: focus.sessionScore < 80)
            Text("Beat \(focus.sessionScore) on \(focus.skill.displayName.lowercased()) to see it improve.")
                .font(.caption)
                .foregroundStyle(HomeColor.inactive)
        }
        .drillCard()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DrillTopBar(title: focus.map { "\($0.skill.displayName) drill" } ?? "Your drill")

                taskCard

                if let focus {
                    focusCard(focus)
                } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label(session == nil ? "How to do it" : "Why this drill",
                          systemImage: session == nil ? "list.bullet" : "lightbulb")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    Text(drillText)
                        .font(.system(size: 15))
                        .foregroundStyle(HomeColor.text)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .drillCard()

                if let session,
                   let skills = session.sessionSkillScore,
                   let weakest = skills.namedScores.first(where: { $0.name == weakSkillOverride }) ?? skills.weakest,
                   let strongest = skills.namedScores.filter({ $0.name != weakest.name }).max(by: { $0.score < $1.score }) {
                    VStack(alignment: .leading, spacing: 12) {
                        DrillSectionHeader("From that \(session.mode.title.lowercased())")
                        VStack(spacing: 16) {
                            DrillSkillBar(name: weakest.name, score: weakest.score, isWeak: true)
                            DrillSkillBar(name: strongest.name, score: strongest.score)
                        }
                        .drillCard()
                    }
                }
                }

                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        DrillSectionHeader("Respond with")
                        ResponseModePicker(selection: $responseMode)
                        Text(responseMode.hint)
                            .font(.caption)
                            .foregroundStyle(HomeColor.inactive)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(HomeColor.olive)
                        Text("~\(XPService.drillXP(improvement: 0))+ XP")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HomeColor.inactive)
                    }

                    // Opens the recorder. The drill is saved (XP, streak) only after
                    // the response is recorded and analyzed there.
                    // Not while another drill is loading: the recording would be saved
                    // under whichever drill arrived.
                    Button {
                        recorderRequest = recordingRequest
                    } label: {
                        Label("Start recording", systemImage: "record.circle")
                    }
                    .buttonStyle(DrillPrimaryButtonStyle())
                    .disabled(isFindingAnother || (focus != nil && (prompt ?? "").isEmpty))

                    Button {
                        Task { await getDifferentDrill() }
                    } label: {
                        if isFindingAnother {
                            HStack(spacing: 8) {
                                ProgressView().tint(HomeColor.purple)
                                Text("Finding another drill…")
                            }
                        } else {
                            Text(focus.map { "Try a different \($0.skill.displayName.lowercased()) exercise" }
                                 ?? "Get a different drill")
                        }
                    }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                    .disabled(isFindingAnother)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $recorderRequest, onDismiss: {
            // Badge popup takes priority; feedback waits until it dismisses.
            if unlockedBadge != nil { return }
            if let pendingFeedback {
                feedback = pendingFeedback
                self.pendingFeedback = nil
            }
        }) { request in
            DrillRecordingView(request: request) { outcome in
                // This drill counts toward today's goal (one a day, see StreakService).
                pendingFeedback = .make(from: outcome, dailyGoalMet: true)
                if let badge = outcome.newBadges.first {
                    unlockedBadge = badge
                    unlockedBadgeXP = outcome.xp
                }
                // The streak was saved to Firestore; reload the signed-in user so
                // Home, Practice and Profile show the new streak.
                Task { await auth.refreshCurrentUser() }
            }
        }
        .navigationDestination(item: $feedback) { feedback in
            DrillFeedbackView(
                feedback: feedback,
                // "Next recommended drill" lands them on a fresh drill back on this screen.
                onNextDrill: { Task { await getDifferentDrill() } },
                // Same drill again: the recorder reopens once this screen is back.
                onRetry: { retryPending = true },
                // Leave the drill too, not just its feedback.
                onBackToLibrary: { (onBackToLibrary ?? { dismiss() })() },
                backToLibraryTitle: focus == nil ? "Back to library" : "Back to feedback"
            )
        }
        .sheet(isPresented: $showPromptPicker) {
            if let focus {
                DrillPromptPicker(
                    mode: focus.mode,
                    sessionPrompt: session?.savedPrompt,
                    selection: prompt
                ) { prompt = $0 }
            }
        }
        .onAppear {
            guard retryPending else { return }
            retryPending = false
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                recorderRequest = recordingRequest
            }
        }
        .overlay {
            if let badge = unlockedBadge {
                BadgeUnlockedView(
                    badge: badge,
                    xpEarned: unlockedBadgeXP,
                    onViewBadge: {
                        dismissBadgeAndShowFeedback()
                    },
                    onKeepGoing: {
                        dismissBadgeAndShowFeedback()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                .zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.3), value: unlockedBadge == nil)
    }

    private func dismissBadgeAndShowFeedback() {
        unlockedBadge = nil
        if let pendingFeedback {
            feedback = pendingFeedback
            self.pendingFeedback = nil
        }
    }

    /// The drill on screen, for the recorder.
    private var recordingRequest: DrillRecordingRequest {
        DrillRecordingRequest(
            mode: focus?.mode ?? session?.mode ?? starterMode ?? .interview,
            kind: drill,
            prompt: topic ?? "",
            coachNote: drillText,
            sourceSession: session,
            responseMode: responseMode,
            focus: focus.map { ($0.skill.rawValue, $0.sessionScore) }
        )
    }

    private func getDifferentDrill() async {
        if let focus {
            // Focus drill: next exercise for the same skill, same prompt.
            let options = FocusDrillType.options(for: focus.skill)
            let index = options.firstIndex { $0.rawValue == drill.rawValue } ?? -1
            let next = options[(index + 1) % options.count]
            drill = next
            drillText = focus.coachNote(for: next)
        } else if let session {
            // Generated drill: ask again for this session, skipping drills already shown.
            // Once every drill in the mode has been shown, start over (minus the current one).
            // Demo drill: stay on the override skill's drills, and write about that skill.
            let lockedSkill = weakSkillOverride.flatMap(DrillSkill.init(rawValue:))
            let otherSkills: Set<String> = lockedSkill.map { skill in
                Set(session.mode.drillOptions.filter { DrillCatalog.skill(of: $0) != skill }.map(\.rawValue))
            } ?? []
            let allowed = Set(session.mode.drillOptions.map(\.rawValue)).subtracting(otherSkills)
            if allowed.isSubset(of: shownDrills) {
                shownDrills = [drill.rawValue]
            }
            isFindingAnother = true
            defer { isFindingAnother = false }
            let next = await DrillGenerator.generate(
                for: session,
                writer: lockedSkill.map { OpenAIDrillContextWriter(focusSkill: $0) },
                excluding: shownDrills.union(otherSkills)
            )
            drill = next.drill
            drillText = next.drillContext
            shownDrills.insert(next.drill.rawValue)
        } else if !alternatives.isEmpty {
            // Solo drill: move to the next one in the list, wrapping around.
            let index = alternatives.firstIndex {
                $0.drill.rawValue == drill.rawValue && $0.mode == starterMode
            } ?? -1
            let next = alternatives[(index + 1) % alternatives.count]
            drill = next.drill
            drillText = next.coachNote
            prompt = next.prompt
            starterMode = next.mode
        }
    }
}

#Preview {
    NavigationStack {
        DrillDetailView(
            session: DebateSessions.debateSession1,
            responseMode: .audio,
            drill: DrillTaskType.closingStatement,
            drillText: "Your argument didn't fully wrap up your stance. You should try delivering a concise closing statement for your side."
        )
    }
    .environment(AuthManager())
}

#Preview("Starter drill") {
    let starter = Session.Mode.interview.starterDrills[0]
    NavigationStack {
        DrillDetailView(
            prompt: starter.prompt,
            starterMode: .interview,
            responseMode: .audio,
            drill: starter.drill,
            drillText: starter.coachNote
        )
    }
    .environment(AuthManager())
}

#Preview("Focus drill") {
    NavigationStack {
        DrillDetailView(
            focus: FocusDrill(
                skill: .clarity,
                sessionScore: 62,
                kind: .noFillers,
                evidence: ["You said \"um\" 6 times and \"like\" 3 times", "You sped up at 2:41"],
                mode: .interview
            ),
            session: InterviewSessions.lastFive.first
        )
    }
    .environment(AuthManager())
}
