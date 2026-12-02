//
//  SavedSessionAnalysisView.swift
//  Sonora
//
//  Created by Nidhi Nagumalla on 10/28/26.
//


import SwiftUI

/// A past session's analysis, opened from Past sessions. Shows the same feedback
/// screen as right after a session (SessionFeedbackView), with the scores saved for
/// this user. A session that was never analyzed is analyzed here from the user's own
/// recording, and the result is saved so Progress, the heatmap and the counts pick it up.
struct SavedSessionAnalysisView: View {
    let session: Session
    /// Shown on the Rematch button; nil for AI sessions.
    var opponentName: String? = nil
    /// For sharing this session to the Community feed (opt-in, from the Share button).
    var postService: any PostServicing = PostService()

    @Environment(AuthManager.self) private var auth
    @State private var model = SavedSessionAnalysisModel()
    @State private var showShare = false
    @State private var isRematching = false
    @State private var rematchMessage: String?

    var body: some View {
        Group {
            if let feedback = model.feedback {
                SessionFeedbackView(
                    feedback: feedback,
                    transcript: model.transcript,
                    report: model.report,
                    videoURL: model.videoURL,
                    actions: AnyView(actionButtons(overall: feedback.overallScore)),
                    sessionID: session.id,
                    userID: auth.userID,
                    drillMode: session.mode,
                    drillSession: session
                )
            } else {
                statusScreen
            }
        }
        .sheet(isPresented: $showShare) {
            if let feedback = model.feedback {
                NewPostView(
                    postService: postService,
                    title: "Share session",
                    draft: NewPost(content: "", kind: .sessionCompleted,
                                   snapshot: "\(session.mode.title) · \(feedback.overallScore)/100",
                                   sessionId: session.id)
                ) { _ in }
            }
        }
        .alert(
            "Rematch",
            isPresented: Binding(
                get: { rematchMessage != nil },
                set: { if !$0 { rematchMessage = nil } }
            )
        ) {
            Button("OK") { rematchMessage = nil }
        } message: {
            Text(rematchMessage ?? "")
        }
        .task {
            model.start(session: session, userID: auth.userID)
        }
    }

    // MARK: - Loading / empty / error (same look as the drill screens)

    private var statusScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DrillTopBar(title: session.mode.title)

                switch model.phase {
                case .loading, .ready:
                    ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity).padding(.top, 40)
                case .analyzing:
                    statusCard(mood: .thinking,
                               text: "Analyzing your recording. This can take a minute.",
                               showsSpinner: true)
                case .noAnalysis:
                    statusCard(mood: .thinking,
                               text: "There's no analysis for this session yet. Its recording may still be uploading, so check back soon.")
                case .failed(let message):
                    VStack(spacing: 8) {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(HomeColor.inactive)
                            .multilineTextAlignment(.center)
                        Button("Try again") { model.retry(session: session, userID: auth.userID) }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HomeColor.purple)
                    }
                    .frame(maxWidth: .infinity)
                    .drillCard()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func statusCard(mood: TuxleyMood, text: String, showsSpinner: Bool = false) -> some View {
        HStack(spacing: 14) {
            Tuxley(mood: mood)
                .frame(width: 52, height: 60)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(HomeColor.inactive)
                .fixedSize(horizontal: false, vertical: true)
            if showsSpinner {
                Spacer(minLength: 0)
                ProgressView().tint(HomeColor.purple)
            }
        }
        .drillCard()
    }

    // MARK: - Share / Rematch

    private func actionButtons(overall: Int) -> some View {
        VStack(spacing: 10) {
            Button {
                showShare = true
            } label: {
                Label("Share with friends", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(FeedbackOutlineButtonStyle())

            if session.opponentType == .human {
                Button {
                    Task { await rematch() }
                } label: {
                    if isRematching {
                        ProgressView().tint(FeedbackColor.plum)
                    } else {
                        Label(opponentName.map { "Rematch \($0)" } ?? "Rematch",
                              systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(FeedbackOutlineButtonStyle())
                .disabled(isRematching)
            }
        }
    }

    private func rematch() async {
        guard let currentUserID = auth.userID else {
            rematchMessage = "You must be signed in to rematch."
            return
        }
        guard let opponentID = session.participants.first(where: { $0 != currentUserID }) else {
            rematchMessage = "Could not find your previous opponent."
            return
        }
        if session.mode == .debate &&
            (session.prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            rematchMessage = "This debate has no saved question, so a rematch cannot be created."
            return
        }

        isRematching = true
        defer { isRematching = false }
        do {
            _ = try await inviteFriendToSession(
                fromUserId: currentUserID,
                toUserId: opponentID,
                mode: session.mode,
                prompt: session.prompt
            )
            rematchMessage = "Rematch invitation sent!"
        } catch {
            rematchMessage = "Failed to send invitation: \(error.localizedDescription)"
        }
    }
}

/// Outlined full-width button under the feedback cards.
private struct FeedbackOutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(FeedbackColor.plum)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(FeedbackColor.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(FeedbackColor.cardBorder))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Model

/// Loads (or, for a session never analyzed, runs) one past session's analysis.
/// Owns the work so leaving and re-entering the screen doesn't restart it.
@MainActor
@Observable
final class SavedSessionAnalysisModel {
    enum Phase: Equatable {
        case loading, analyzing, ready, noAnalysis
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var feedback: SessionFeedback?
    private(set) var transcript = Transcript(words: [])
    private(set) var report = AnalysisReport(
        scores: SessionScores(engagement: 0, confidence: 0, clarity: 0, content: nil),
        summary: "",
        metrics: [],
        findings: []
    )
    private(set) var videoURL: URL?
    private var started = false

    func start(session: Session, userID: String?) {
        guard !started else { return }
        started = true
        Task { await load(session: session, userID: userID) }
    }

    func retry(session: Session, userID: String?) {
        started = false
        phase = .loading
        start(session: session, userID: userID)
    }

    private func load(session: Session, userID: String?) async {
        guard let userID else {
            phase = .failed("You must be signed in to view this analysis.")
            return
        }
        let speechType = session.mode.speechType

        // Interview/speech are scored on this user's own turn only: key the caches per-user
        // and trim the clip to their speaking window (nil → whole clip).
        let cacheUserID = SessionStructure.isPerUserScored(session) ? userID : nil
        let window = SessionStructure.speakingWindow(for: userID, in: session)

        // This user's own clip (scores should be about them, not the merged call),
        // falling back to the session's main recording.
        let recordingPath = session.videos?[userID] ?? session.video
        async let download = Self.downloadRecording(recordingPath)
        async let cachedTranscript = try? await TranscriptStore().load(sessionID: session.id, userID: cacheUserID)
        async let history = (try? await SessionScoreHistoryStore().overallHistory(forUserID: userID)) ?? []

        // Earlier sessions only, so "points from your last" compares to the one before this.
        let allScores = await history
        let earlier = allScores.firstIndex { $0.sessionID == session.id }
            .map { Array(allScores[..<$0]) } ?? allScores
        // Each earlier session scored with its own type (SessionScorer.overall).
        let pastOveralls = earlier.map { Double($0.overall) }

        // 1. Already analyzed: show the saved scores. Moments come from the cached
        //    transcript, since only the scores and summary are saved.
        if let stored = await Self.storedReport(for: session, userID: userID) {
            let transcript = await cachedTranscript ?? Transcript(words: [])
            var report = stored
            if report.findings.isEmpty, !transcript.words.isEmpty {
                report.findings = SessionAnalyzer()
                    .score(transcript: transcript, speechType: speechType).report.findings
            }
            show(SessionAnalyzer.Result(
                    transcript: transcript,
                    report: report,
                    overall: SessionScorer.overall(for: report.scores, speechType: speechType)),
                 session: session, pastOveralls: pastOveralls)
            // Trim the played clip to the turn so it lines up with the per-turn transcript
            // and findings above.
            videoURL = await Self.trimmed(download, to: window)
            return
        }

        // 2. Never analyzed: analyze the recording now, then save it.
        guard recordingPath != nil else {
            phase = .noAnalysis
            return
        }
        phase = .analyzing
        guard let rawVideo = await download else {
            phase = .failed("Couldn't download this session's recording.")
            return
        }
        let video = await Self.trimmed(rawVideo, to: window) ?? rawVideo
        videoURL = video
        do {
            let result = try await SessionAnalyzer()
                .analyze(videoURL: video, speechType: speechType, sessionID: session.id, userID: cacheUserID)
            // No speech → nothing to score; don't show/save fake default scores.
            guard !result.transcript.words.isEmpty else {
                phase = .noAnalysis
                return
            }
            show(result, session: session, pastOveralls: pastOveralls)
            await SessionReviewModel.persist(result.report, sessionID: session.id, userID: userID,
                                             perUser: cacheUserID != nil)
        } catch {
            phase = .failed("Couldn't analyze this session: \(error.localizedDescription)")
        }
    }

    /// Trims a downloaded clip to a speaking-turn window; returns it unchanged when there's
    /// no window (whole-clip session) and nil when there was no clip to download.
    private static func trimmed(_ url: URL?, to window: ClosedRange<TimeInterval>?) async -> URL? {
        guard let url else { return nil }
        guard let window else { return url }
        return (try? await MediaTrimmer.trim(url, to: window)) ?? url
    }

    private func show(_ result: SessionAnalyzer.Result, session: Session, pastOveralls: [Double]) {
        transcript = result.transcript
        report = result.report
        let made = SessionFeedback.make(
            result,
            speechType: session.mode.speechType,
            trend: SessionReviewModel.trend(history: pastOveralls, currentOverall: result.overall)
        )
        feedback = made.with(
            sessionType: session.mode.title,
            duration: session.durationSeconds.map { $0.asSpoken }
        )
        phase = .ready
    }

    /// This user's saved analysis: their Feedback document, or the scores on the
    /// session when they're this user's. Nil = never analyzed.
    private static func storedReport(for session: Session, userID: String) async -> AnalysisReport? {
        if var report = try? await SessionFeedbackService.fetchFeedback(sessionID: session.id, userID: userID) {
            if report.summary.isEmpty, session.ownSkillScore(for: userID) != nil {
                report.summary = session.summary ?? ""
            }
            return report
        }
        guard let score = session.ownSkillScore(for: userID) else { return nil }
        return AnalysisReport(
            scores: SessionScores(
                engagement: score.engagement.score,
                confidence: score.confidence.score,
                clarity: score.clarity.score,
                // Unscored content is saved as 0 (SessionScoreMapper).
                content: score.content.score > 0 ? score.content.score : nil
            ),
            summary: session.summary ?? "",
            metrics: [],
            findings: []
        )
    }

    private static func downloadRecording(_ path: String?) async -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if let url = URL(string: path), url.scheme != nil { return url }   // already a full URL
        do {
            return try await RecordingUploader.download(path: path)
        } catch {
            print("Downloading recording \(path) failed: \(error)")
            return nil
        }
    }
}

extension SessionFeedback {
    /// A copy with the session's real type name and length (the transcript's last
    /// word, which `make` uses, is missing when there's no saved transcript).
    func with(sessionType: String, duration: String?) -> SessionFeedback {
        SessionFeedback(
            sessionType: sessionType,
            duration: duration ?? self.duration,
            overallScore: overallScore,
            pointsChange: pointsChange,
            skills: skills,
            timeline: timeline,
            moment: moment,
            momentCount: momentCount,
            recentScores: recentScores,
            progressChange: progressChange,
            summary: summary,
            isLoading: isLoading
        )
    }
}
