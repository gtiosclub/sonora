//
//  DrillDetailView.swift
//  Sonora
//
//  Created by Eshaan Dixit on 10/13/26.
//

import SwiftUI

struct DrillDetailView: View {
    /// The past session the drill came from. nil for a starter drill.
    let session: Session?
    /// Set for a starter drill: "Get a different drill" moves to the mode's next starter drill.
    let starterMode: Session.Mode?
    let responseMode: DrillResponseMode

    // The drill on screen. "Get a different drill" replaces these.
    @State private var drill: any DrillKind
    @State private var drillText: String
    /// What to talk about when there's no session (a starter drill's prompt).
    @State private var prompt: String?
    /// rawValues of every drill shown on this screen, so a new one is never a repeat.
    @State private var shownDrills: Set<String>
    @State private var isFindingAnother = false

    init(
        session: Session? = nil,
        prompt: String? = nil,
        starterMode: Session.Mode? = nil,
        responseMode: DrillResponseMode,
        drill: any DrillKind,
        drillText: String
    ) {
        self.session = session
        self.starterMode = starterMode
        self.responseMode = responseMode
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
                    Label(responseMode.title, systemImage: responseMode.icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(HomeColor.inactive)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                    } label: {
                        Label("Start recording", systemImage: "record.circle")
                    }
                    .buttonStyle(DrillPrimaryButtonStyle())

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
        } else if let starterMode {
            // Starter drill: move to the next one in the mode's list, wrapping around.
            let starters = starterMode.starterDrills
            guard !starters.isEmpty else { return }
            let index = starters.firstIndex { $0.drill.rawValue == drill.rawValue } ?? -1
            let next = starters[(index + 1) % starters.count]
            drill = next.drill
            drillText = next.coachNote
            prompt = next.prompt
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
}
