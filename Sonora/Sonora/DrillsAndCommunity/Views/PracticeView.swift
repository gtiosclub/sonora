//
//  PracticeView.swift
//  Sonora
//

import SwiftUI

/// The Practice tab: pick a mode to open its drills.
struct PracticeView: View {
    @State private var showDeveloperTools = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SonoraTopBar(title: "Practice") {
                    Color.clear.frame(width: 44, height: 44)
                } trailing: {
                    Color.clear.frame(width: 44, height: 44)
                }

                DrillBanner(
                    mood: .wave,
                    title: "Practice your weak spots",
                    message: "Pick a mode and Tuxley will choose a quick drill for you."
                )

                VStack(alignment: .leading, spacing: 10) {
                    DrillSectionHeader("Drills")
                    modeRow(.debate, subtitle: "Openings, new arguments, cross-examination")
                    modeRow(.interview, subtitle: "STAR answers and tough questions")
                    modeRow(.speech, subtitle: "Hooks, pacing and vocal variety")
                }

                // The old Practice page (ContentView): test screens and Sign out.
                Button {
                    showDeveloperTools = true
                } label: {
                    Label("Developer tools", systemImage: "wrench.and.screwdriver")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(HomeColor.inactive)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showDeveloperTools) {
            ContentView()
        }
    }

    private func modeRow(_ mode: Session.Mode, subtitle: String) -> some View {
        NavigationLink {
            DrillListView(mode: mode)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: mode.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HomeColor.purple)
                    .frame(width: 38, height: 38)
                    .background(Color(hex: 0xEDEBF8), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(mode.title) drills")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(HomeColor.text)
            }
            .drillCard()
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    NavigationStack {
        PracticeView()
    }
    .environment(AuthManager())
}
