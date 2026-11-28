//
//  DrillHistoryView.swift
//  Sonora
//

import SwiftUI

/// Past drills (opened from Profile): every completed drill, newest first.
/// Tap one for its details.
struct DrillHistoryView: View {
    private enum LoadState { case loading, loaded, failed }

    @Environment(AuthManager.self) private var auth
    @State private var drills: [Drill] = []
    @State private var state: LoadState = .loading

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DrillTopBar(title: "Past drills")

                switch state {
                case .loading:
                    ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity).padding(.top, 40)
                case .failed:
                    VStack(spacing: 8) {
                        Text("Couldn't load your drills.")
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.inactive)
                        Button("Try again") { Task { await load() } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HomeColor.purple)
                    }
                    .frame(maxWidth: .infinity)
                    .drillCard()
                case .loaded where drills.isEmpty:
                    HStack(spacing: 14) {
                        Tuxley(mood: .thinking)
                            .frame(width: 52, height: 60)
                        Text("No drills yet. Finished drills will show up here.")
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.inactive)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .drillCard()
                case .loaded:
                    VStack(spacing: 0) {
                        ForEach(Array(drills.enumerated()), id: \.element.id) { index, drill in
                            if index > 0 {
                                Divider().padding(.leading, 60)
                            }
                            NavigationLink {
                                DrillHistoryDetailView(drill: drill)
                            } label: {
                                row(drill)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border.opacity(0.7)))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .refreshable { await load() }
    }

    private func row(_ drill: Drill) -> some View {
        HStack(spacing: 12) {
            Image(systemName: drill.kindIcon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(HomeColor.purple)
                .frame(width: 34, height: 34)
                .background(Color(hex: 0xEDEBF8), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(drill.subSkill)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HomeColor.text)
                Text("\(drill.mode.title) · \(drill.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption2.bold())
                .foregroundStyle(HomeColor.inactive)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func load() async {
        guard let userId = auth.userID else {
            state = .failed
            return
        }
        if drills.isEmpty { state = .loading }
        do {
            drills = try await DrillCompletionService.completedDrills(userId: userId)
            state = .loaded
        } catch {
            print("Loading past drills failed: \(error)")
            state = drills.isEmpty ? .failed : .loaded
        }
    }
}

/// One past drill: what it was, the coach's note, and what it earned.
struct DrillHistoryDetailView: View {
    let drill: Drill

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DrillTopBar(title: "Drill")

                DrillBanner(
                    mood: .happy,
                    title: drill.subSkill,
                    message: drill.prompt,
                    badge: drill.date.formatted(date: .abbreviated, time: .shortened)
                )

                if !drill.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Coach's note", systemImage: drill.kindIcon)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(HomeColor.purple)
                        Text(drill.summary)
                            .font(.system(size: 15))
                            .foregroundStyle(HomeColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .drillCard()
                }

                VStack(spacing: 12) {
                    detailRow("Mode", drill.mode.title)
                    detailRow("Based on", drill.sourceSession?.displayPrompt ?? "A practice prompt")
                    if drill.skill.id != "general" {
                        detailRow("Skill worked on", drill.skill.id.capitalized)
                    }
                    if drill.improvement != 0 {
                        detailRow("Improvement", "\(drill.improvement > 0 ? "+" : "")\(drill.improvement)")
                    }
                    detailRow("XP earned", "\(XPService.drillXP(for: drill))")
                }
                .drillCard()

                if !drill.transcript.isEmpty {
                    textCard("What you said", drill.transcript)
                }
                if !drill.results.isEmpty {
                    textCard("Results", drill.results)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(HomeColor.inactive)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HomeColor.text)
                .multilineTextAlignment(.trailing)
        }
    }

    private func textCard(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DrillSectionHeader(title)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(HomeColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .drillCard()
    }
}

extension Drill {
    /// The icon of this drill's type (e.g. a flag for a closing statement).
    var kindIcon: String {
        mode.drillOptions.first { $0.rawValue == (drillKind ?? taskType?.rawValue) }?.icon
            ?? "figure.mind.and.body"
    }
}

#Preview {
    NavigationStack {
        DrillHistoryDetailView(drill: DebateSessions.drill(
            "d1", from: DebateSessions.debateSession1, task: .closingStatement,
            day: 20, prompt: "Should companies adopt a four-day workweek?"))
    }
}
