//
//  DrillSessionPickerView.swift
//  Sonora
//

import SwiftUI

/// Opened after picking a drill in the library: choose which past session the drill
/// is based on, or do it without one (the drill's practice prompt).
struct DrillSessionPickerView: View {
    /// The drill picked in the library, with its practice prompt.
    let starter: StarterDrill
    /// Solo drills "Get a different drill" cycles through when no session is chosen.
    let alternatives: [StarterDrill]
    /// The user's analyzed sessions in the drill's mode, newest first.
    let sessions: [Session]

    /// nil = no session (use the practice prompt).
    @State private var selectedSessionId: String?
    @State private var isGenerating = false
    @State private var generated: DrillPrompt?
    @State private var showDrill = false

    init(starter: StarterDrill, alternatives: [StarterDrill], sessions: [Session]) {
        self.starter = starter
        self.alternatives = alternatives
        self.sessions = sessions
        _selectedSessionId = State(initialValue: sessions.first?.id)
    }

    private var selectedSession: Session? {
        sessions.first { $0.id == selectedSessionId }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DrillTopBar(title: starter.drill.title)

                Text(starter.drill.instruction)
                    .font(.subheadline)
                    .foregroundStyle(HomeColor.text)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    DrillSectionHeader("Base it on")

                    if sessions.isEmpty {
                        Text("No analyzed \(starter.mode.title.lowercased())s yet.")
                            .font(.caption)
                            .foregroundStyle(HomeColor.inactive)
                    }

                    ForEach(sessions) { session in
                        Button {
                            selectedSessionId = session.id
                        } label: {
                            SessionRow(session: session, isSelected: session.id == selectedSessionId)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        selectedSessionId = nil
                    } label: {
                        noSessionRow
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Task { await getDrill() }
                } label: {
                    if isGenerating {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Writing your drill…")
                        }
                    } else {
                        Label("Get drill", systemImage: "sparkles")
                    }
                }
                .buttonStyle(DrillPrimaryButtonStyle())
                .disabled(isGenerating)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showDrill) {
            if let session = selectedSession, let generated {
                DrillDetailView(
                    session: session,
                    responseMode: .audio,
                    drill: generated.drill,
                    drillText: generated.drillContext
                )
            } else {
                DrillDetailView(
                    prompt: starter.prompt,
                    starterMode: starter.mode,
                    alternatives: alternatives,
                    responseMode: .audio,
                    drill: starter.drill,
                    drillText: starter.coachNote
                )
            }
        }
    }

    /// "No session" option: shows the drill's own practice prompt.
    private var noSessionRow: some View {
        let isSelected = selectedSessionId == nil
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: isSelected ? "checkmark" : "text.bubble")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isSelected ? .white : HomeColor.purple)
                .frame(width: 38, height: 38)
                .background(isSelected ? HomeColor.purple : Color(hex: 0xEDEBF8), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("No session: use a practice prompt")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HomeColor.purple)
                Text(starter.prompt)
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .drillCard(selected: isSelected)
    }

    private func getDrill() async {
        generated = nil
        if let session = selectedSession {
            // This drill type, written for the chosen session.
            isGenerating = true
            defer { isGenerating = false }
            let others = Set(session.mode.drillOptions.map(\.rawValue)).subtracting([starter.drill.rawValue])
            generated = await DrillGenerator.generate(for: session, excluding: others)
        }
        showDrill = true
    }
}

#Preview {
    let starter = Session.Mode.debate.starterDrills[0]
    NavigationStack {
        DrillSessionPickerView(
            starter: starter,
            alternatives: Session.Mode.debate.starterDrills,
            sessions: Session.Mode.debate.sampleSessions
        )
    }
    .environment(AuthManager())
}
