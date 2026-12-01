//
//  DrillDetailView.swift
//  Sonora
//
//  Created by Eshaan Dixit on 10/13/26.
//

import SwiftUI

struct DrillDetailView: View {
    @Environment(AuthManager.self) private var auth

    /// The past session the drill came from. nil for a starter drill.
    let session: Session?
    /// Audio only or video. Picked on this screen, before recording.
    @State private var responseMode: DrillResponseMode
    /// Solo drills "Get a different drill" cycles through when there's no session
    /// (the mode's starter drills, or a skill's drills in the library).
    private let alternatives: [StarterDrill]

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
    @State private var showRecording = false
    /// Completing the drill (saving it + awarding XP/streak).
    @State private var isCompleting = false
    /// Set when a drill is finished; pushes the feedback screen.
    @State private var feedback: DrillFeedback?

    init(
        session: Session? = nil,
        prompt: String? = nil,
        starterMode: Session.Mode? = nil,
        alternatives: [StarterDrill]? = nil,
        responseMode: DrillResponseMode,
        drill: any DrillKind,
        drillText: String
    ) {
        self.session = session
        _starterMode = State(initialValue: starterMode)
        self.alternatives = alternatives ?? starterMode?.starterDrills ?? []
        _responseMode = State(initialValue: responseMode)
        _drill = State(initialValue: drill)
        _drillText = State(initialValue: drillText)
        _prompt = State(initialValue: prompt)
        _shownDrills = State(initialValue: [drill.rawValue])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DrillTopBar(title: "Your drill")

                DrillBanner(mood: .happy, title: drill.title, message: session?.displayPrompt ?? prompt ?? "", badge: "2 min drill")

                VStack(alignment: .leading, spacing: 10) {
                    Label("Coach's note", systemImage: drill.icon)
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
                   let weakest = skills.weakest,
                   let strongest = skills.strongest {
                    VStack(alignment: .leading, spacing: 12) {
                        DrillSectionHeader("From that \(session.mode.title.lowercased())")
                        VStack(spacing: 16) {
                            DrillSkillBar(name: weakest.name, score: weakest.score, isWeak: true)
                            DrillSkillBar(name: strongest.name, score: strongest.score)
                        }
                        .drillCard()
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
                            .foregroundStyle(SonoraColor.accent)
                        Text("~\(XPService.drillXP(improvement: 0))+ XP")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(SonoraColor.textSecondary)
                    }

                    // Placeholder: drill recording/scoring isn't built yet, so this
                    // finishes the drill (saves it, awards XP/streak) and shows the
                    // feedback screen. Swap for the real recording flow when it lands.
                    Button {
                        showRecording = true
                        Task { await finishDrill() }
                    } label: {
                        if isCompleting {
                            HStack(spacing: 8) {
                                ProgressView().tint(.white)
                                Text("Saving your drill…")
                            }
                        } else {
                            Label("Start recording", systemImage: "record.circle")
                        }
                    }
                    .buttonStyle(DrillPrimaryButtonStyle())
                    .disabled(isCompleting)

                    Button {
                        Task { await getDifferentDrill() }
                    } label: {
                        if isFindingAnother {
                            HStack(spacing: 8) {
                                ProgressView().tint(HomeColor.purple)
                                Text("Finding another drill…")
                            }
                        } else {
                            Text("Get a different drill")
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
        .navigationDestination(isPresented: $showRecording) {
            DrillRecordingView(
                drill: drill,
                drillText: drillText,
                prompt: session?.displayPrompt ?? prompt ?? "",
                mode: session?.mode ?? starterMode ?? .speech,
                session: session
            )
        .navigationDestination(item: $feedback) { feedback in
            DrillFeedbackView(
                feedback: feedback,
                // "Next recommended drill" lands them on a fresh drill back on this screen.
                onNextDrill: { Task { await getDifferentDrill() } }
                // Retry / Back to library just pop back to this drill for now.
            )
        }
    }

    /// Finishes the drill on screen: saves it, awards XP and advances the streak,
    /// then shows the feedback screen. Delivery isn't scored yet, so `improvement`
    /// stays 0 and the feedback screen shows its "not scored yet" state.
    private func finishDrill() async {
        guard let userId = auth.userID else { return }
        isCompleting = true
        defer { isCompleting = false }
        do {
            let outcome = try await DrillCompletionService.complete(
                userId: userId,
                mode: session?.mode ?? starterMode ?? .interview,
                kind: drill,
                prompt: session?.displayPrompt ?? prompt ?? "",
                coachNote: drillText,
                sourceSession: session
            )
            let initial = auth.currentUser?.username.first.map { String($0).uppercased() }
            feedback = .make(from: outcome, userInitial: initial)
        } catch {
            print("Drill completion failed: \(error.localizedDescription)")
        }
    }

    private func getDifferentDrill() async {
        if let session {
            // Generated drill: ask again for this session, skipping drills already shown.
            // Once every drill in the mode has been shown, start over (minus the current one).
            if shownDrills.count >= session.mode.drillOptions.count {
                shownDrills = [drill.rawValue]
            }
            isFindingAnother = true
            defer { isFindingAnother = false }
            let next = await DrillGenerator.generate(for: session, excluding: shownDrills)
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
