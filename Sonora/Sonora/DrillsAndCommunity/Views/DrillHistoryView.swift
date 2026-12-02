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
                    VStack(spacing: 12) {
                        ForEach(drills) { drill in
                            NavigationLink {
                                DrillHistoryDetailView(drill: drill)
                            } label: {
                                row(drill)
                            }
                            .buttonStyle(.plain)
                            .glassCard(cornerRadius: 18, interactive: true)
                        }
                    }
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
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// One past drill, laid out like the drill feedback screen (and the session feedback
/// screen it follows): score, skill breakdown, the recorded response, then details.
/// The drill (with its recording) can be posted to the feed from here.
struct DrillHistoryDetailView: View {
    let drill: Drill

    @State private var showPost = false
    @State private var posted = false
    @State private var showTranscript = false
    // lazy inside PostService, so this doesn't touch Firebase until posting
    @State private var postService = PostService()

    private var feedback: DrillFeedback {
        .make(from: drill, xp: XPService.drillXP(for: drill))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                FeedbackHeader(
                    title: "Drill Feedback",
                    subtitle: "\(drill.subSkill) · \(drill.date.formatted(date: .abbreviated, time: .omitted))",
                    backTitle: "Past drills",
                    mascotAsset: "TuxleyHappy"
                )
                DrillScoreCard(feedback: feedback)
                section("Skill Breakdown") { DrillSkillBreakdown(skills: feedback.skills) }
                if !drill.summary.isEmpty {
                    section("Feedback") {
                        Text(drill.summary)
                            .font(.system(size: 14))
                            .foregroundStyle(FeedbackColor.plum)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .feedbackCard()
                    }
                }

                if let path = drill.recordingPath {
                    section("Your Response") {
                        VStack(alignment: .leading, spacing: 14) {
                            DrillRecordingPlayer(path: path, isVideo: drill.recordingIsVideo ?? false)
                            if !drill.transcript.isEmpty { transcriptToggle }
                        }
                        .feedbackCard()
                    }
                } else if !drill.transcript.isEmpty {
                    section("Your Response") { transcriptToggle.feedbackCard() }
                }

                section("Details") { detailsCard }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(FeedbackColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { postBar }
        .sheet(isPresented: $showPost) {
            NewPostView(
                postService: postService,
                title: drill.recordingPath == nil ? "Post drill" : "Post recording",
                draft: NewPost(
                    content: "",
                    kind: .drillCompleted,
                    snapshot: drill.postSnapshot,
                    drillId: drill.id,
                    recordingPath: drill.recordingPath,
                    recordingIsVideo: drill.recordingIsVideo
                )
            ) { _ in posted = true }
        }
    }

    /// "What you said", collapsed by default so the page stays short.
    private var transcriptToggle: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showTranscript.toggle() }
            } label: {
                HStack {
                    Text("What you said")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FeedbackColor.plum)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FeedbackColor.plumSecondary)
                        .rotationEffect(.degrees(showTranscript ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showTranscript {
                Text(drill.transcript)
                    .font(.system(size: 14))
                    .foregroundStyle(FeedbackColor.plum)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var detailsCard: some View {
        VStack(spacing: 12) {
            detailRow("Based on", drill.sourceSession?.displayPrompt ?? "A practice prompt")
            Rectangle().fill(FeedbackColor.divider).frame(height: 1)
            detailRow("XP earned", "+\(feedback.xp)")
        }
        .feedbackCard()
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(FeedbackColor.plumSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(FeedbackColor.plum)
                .multilineTextAlignment(.trailing)
        }
    }

    private var postBar: some View {
        Button {
            showPost = true
        } label: {
            Label(posted ? "Posted" : drill.recordingPath == nil ? "Post this drill" : "Post your recording",
                  systemImage: posted ? "checkmark" : "square.and.arrow.up")
        }
        .buttonStyle(FeedbackPrimaryButtonStyle())
        .disabled(posted)
        .opacity(posted ? 0.6 : 1)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [FeedbackColor.background.opacity(0), FeedbackColor.background],
                           startPoint: .top, endPoint: .center)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FeedbackSectionTitle(title)
            content()
        }
    }
}

extension Drill {
    /// The pill on a post of this drill, e.g. "Closing Statement · 82/100".
    var postSnapshot: String {
        results.isEmpty ? subSkill : "\(subSkill) · \(skill.score)/100"
    }

    /// The icon of this drill's type (e.g. a flag for a closing statement).
    var kindIcon: String {
        let kind = drillKind ?? taskType?.rawValue
        return mode.drillOptions.first { $0.rawValue == kind }?.icon
            ?? kind.flatMap(FocusDrillType.init(rawValue:))?.icon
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
