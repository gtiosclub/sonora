//
//  SessionReviewView.swift
//  Sonora
//

import SwiftUI

/// Container for a finished session: shows the feedback summary (screen 4) and
/// pushes to the transcript/playback screen (screen 2/3). It owns the data loading
/// so the presentational views stay pure (they just take a value).
///
/// Pass a recording `videoURL` to analyze live. `savedTranscript` is an optional
/// offline fallback that's scored immediately while the live run catches up.
struct SessionReviewView: View {
    let videoURL: URL?
    var savedTranscript: Transcript? = nil
    var speechType: SpeechType = .interview
    /// Pulls this user's past scores to fill the Progress sparkline. Nil = no history.
    var userID: String? = nil
    /// The session being reviewed. When set (with `userID`), the finished analysis is
    /// saved onto `Sessions/{sessionID}` so Progress/Home/Drills can read it back.
    /// Nil for throwaway/demo flows that have no real session document.
    var sessionID: String? = nil
    /// Optional clarifying banner on the feedback screen (e.g. AI debates, which get
    /// solo delivery feedback rather than a scored winner).
    var note: String? = nil

    // Held in @State so the analysis survives view re-creations: the heavy pipeline
    // runs once in a Task the model owns, instead of being tied to (and cancelled
    // with) this view's .task.
    @State private var model = SessionReviewModel()

    var body: some View {
        // SessionFeedbackView owns the push to the transcript screen; we just feed it data.
        // No NavigationStack here: this screen is pushed onto the caller's stack
        // (ContentView), and a nested stack breaks the back button and pushes.
        // If you ever present it as a sheet instead, wrap it in a NavigationStack there.
        Group {
            if model.feedback == nil, let message = model.failureMessage {
                failureView(message)
            } else {
                SessionFeedbackView(
                    feedback: model.feedback ?? .loading(speechType: speechType),
                    transcript: model.transcript,
                    report: model.report,
                    videoURL: videoURL,
                    note: note,
                    sessionID: sessionID,
                    userID: userID
                )
            }
        }
        .task {
            model.start(videoURL: videoURL, savedTranscript: savedTranscript,
                        speechType: speechType, userID: userID, sessionID: sessionID)
        }
    }

    /// Shown when analysis finishes without producing a result, so the screen stops
    /// spinning on the loading state. Retry re-runs the whole pipeline from scratch.
    @ViewBuilder
    private func failureView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(FeedbackColor.plumSecondary)
            Text("Analysis didn't finish")
                .font(.headline)
                .foregroundStyle(FeedbackColor.plum)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(FeedbackColor.plumSecondary)
                .multilineTextAlignment(.center)
            Button("Try again") {
                model.retry(videoURL: videoURL, savedTranscript: savedTranscript,
                            speechType: speechType, userID: userID, sessionID: sessionID)
            }
            .buttonStyle(FeedbackPrimaryButtonStyle())
            .padding(.top, 8)
            .padding(.horizontal, 40)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FeedbackColor.background.ignoresSafeArea())
    }
}

/// Owns the analysis for one review screen. Runs at most once; keeps the expensive
/// pipeline off the view's lifecycle so navigation churn can't cancel and restart it.
@MainActor
@Observable
final class SessionReviewModel {
    /// Nil until the first result lands (the view shows the loading state meanwhile).
    private(set) var feedback: SessionFeedback?
    /// Set when analysis finishes without ever producing a result (e.g. transcription
    /// failed or timed out). Lets the view show an error + Retry instead of spinning on
    /// the loading state forever. Only meaningful while `feedback` is still nil.
    private(set) var failureMessage: String?
    private(set) var transcript = Transcript(words: [])
    private(set) var report = AnalysisReport(
        scores: SessionScores(engagement: 0, confidence: 0, clarity: 0, content: nil),
        summary: "",
        metrics: [],
        findings: []
    )
    private var started = false
    private let analyzer = SessionAnalyzer()
    private let historyStore = SessionScoreHistoryStore()
    private let sessionReportStore = SessionReportStore()
    private let transcriptStore = TranscriptStore()

    /// Past sessions' overall scores (oldest -> newest), fetched once to fill the
    /// Progress sparkline. Empty until loaded, or when there's no user / no history.
    private var historyOveralls: [Double] = []

    /// Kicks off loading once. Safe to call repeatedly (e.g. from a re-run `.task`).
    func start(videoURL: URL?, savedTranscript: Transcript?, speechType: SpeechType,
               userID: String?, sessionID: String?) {
        guard !started else { return }
        started = true
        failureMessage = nil
        // Unstructured Task owned by the model, so a cancelled view `.task` doesn't
        // abort the in-flight analysis.
        Task {
            await load(videoURL: videoURL, savedTranscript: savedTranscript,
                       speechType: speechType, userID: userID, sessionID: sessionID)
        }
    }

    /// Re-runs a failed analysis from scratch. No-op unless we're in the failed state,
    /// so an accidental re-tap can't interrupt an in-flight or finished analysis.
    func retry(videoURL: URL?, savedTranscript: Transcript?, speechType: SpeechType,
               userID: String?, sessionID: String?) {
        guard failureMessage != nil else { return }
        started = false
        start(videoURL: videoURL, savedTranscript: savedTranscript,
              speechType: speechType, userID: userID, sessionID: sessionID)
    }

    private func load(
        videoURL: URL?,
        savedTranscript: Transcript?,
        speechType: SpeechType,
        userID: String?,
        sessionID: String?
    ) async {
        // Pull progress history first so the sparkline is populated on the first paint.
        if let userID {
            // Each past session is scored with its own type, not this session's.
            historyOveralls = ((try? await historyStore.overallHistory(forUserID: userID)) ?? [])
                .map { Double($0.overall) }
        }

        // If this session has already been analyzed, reuse the stored result instead
        // of re-running the pipelines — same scores every time, and no recompute.
        if let sessionID, let stored = await loadStored(sessionID: sessionID) {
            apply(stored, speechType: speechType)
            return
        }

        // Offline-safe scores first, so the screen isn't empty. Scoring is pure CPU,
        // so run it off the main actor to keep the transition smooth.
        if let savedTranscript {
            let analyzer = analyzer
            let base = await Task.detached {
                analyzer.score(transcript: savedTranscript, speechType: speechType)
            }.value
            apply(base, speechType: speechType)
        }

        // A live session is also analyzed in the background (RecordingFinisher) on the
        // original local recording. Wait for that result and reuse it instead of running
        // the Vision + Content/Summary pipelines a second time here — two analyses at
        // once contend for the Neural Engine and make both slower. Falls through to
        // analyzing locally if it never lands (e.g. this device didn't record the clip).
        guard let videoURL else {
            fail("We couldn't find your session recording to analyze.")
            return
        }
        if let sessionID, let stored = await awaitStored(sessionID: sessionID, timeout: 90) {
            apply(stored, speechType: speechType)
            return
        }

        // Then upgrade with the live pipelines (audio + Deepgram + video + content LLM).
        // With a real session, use the cache-aware path (reuses/saves the transcript).
        // Capture the error rather than swallowing it with `try?`: a thrown/empty result
        // must land in the failed state, or the view spins on "Analyzing…" forever.
        // A hard timeout guards against a single unbounded await (on-device LLM, or an
        // offline Firestore read) that would otherwise never return — the cooperative
        // poll timeouts above can't catch that case.
        let analyzer = analyzer
        let result: SessionAnalyzer.Result?
        do {
            result = try await withAnalysisTimeout(seconds: 120) {
                if let sessionID {
                    return try await analyzer.analyze(videoURL: videoURL, speechType: speechType, sessionID: sessionID)
                } else {
                    return try await analyzer.analyze(videoURL: videoURL, speechType: speechType)
                }
            }
        } catch is AnalysisTimeoutError {
            fail("Analysis timed out. Tap Try again.")
            return
        } catch {
            fail("We couldn't finish analyzing your session. \(error.localizedDescription)")
            return
        }
        guard let result else {
            fail("We couldn't finish analyzing your session.")
            return
        }
        apply(result, speechType: speechType)

        // Persist the finished analysis onto the session so Progress, Home and Drills
        // (and the saved-analysis screen) can read it back. Best-effort: a write
        // failure shouldn't disrupt the already-shown results. Needs a real session
        // document to update, so it's skipped for demo flows with no sessionID.
        if let sessionID, let userID {
            // Full report (findings, metrics, overall) so re-opening skips analysis.
            do {
                try await sessionReportStore.save(result, sessionID: sessionID)
            } catch {
                print("Saving the full analysis report failed: \(error.localizedDescription)")
            }
            await Self.persist(result.report, sessionID: sessionID, userID: userID)
        }
    }

    /// Saves a finished analysis onto the session and counts the session for the
    /// user (completed sessions, XP, badges; safe to repeat). Best-effort: failures
    /// are only logged.
    static func persist(_ report: AnalysisReport, sessionID: String, userID: String) async {
        do {
            try await AnalysisReportStore().save(report, sessionID: sessionID, userID: userID)
        } catch {
            print("Saving analysis results failed: \(error.localizedDescription)")
        }
    }

    /// Polls for the background analysis's stored report (RecordingFinisher), so a
    /// freshly finished session reuses it instead of re-analyzing. Returns nil if none
    /// appears within `timeout`, so the caller can fall back to analyzing locally.
    private func awaitStored(sessionID: String, timeout: TimeInterval) async -> SessionAnalyzer.Result? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let stored = await loadStored(sessionID: sessionID) { return stored }
            try? await Task.sleep(nanoseconds: 1_500_000_000)   // 1.5s between polls
        }
        return nil
    }

    /// Rebuilds a previously saved result from the stored report plus the cached
    /// transcript, so a re-opened session shows instantly with identical scores.
    private func loadStored(sessionID: String) async -> SessionAnalyzer.Result? {
        guard let stored = try? await sessionReportStore.load(sessionID: sessionID) else { return nil }
        let transcript = (try? await transcriptStore.load(sessionID: sessionID)) ?? Transcript(words: [])
        return SessionAnalyzer.Result(transcript: transcript, report: stored.report, overall: stored.overall)
    }

    /// Moves to the terminal failed state, but only when there's nothing to show: if a
    /// base (offline) or stored result already landed, we keep those scores rather than
    /// replacing them with an error.
    private func fail(_ message: String) {
        guard feedback == nil else { return }
        failureMessage = message
    }

    private func apply(_ result: SessionAnalyzer.Result, speechType: SpeechType) {
        transcript = result.transcript
        report = result.report
        feedback = .make(result, speechType: speechType, trend: trend(currentOverall: result.overall))
    }

    /// Builds the sparkline series from past sessions plus this one, with the change
    /// vs the previous session. Returns nil when there's nothing to compare against,
    /// so `make` falls back to its flat placeholder.
    private func trend(currentOverall: Int) -> SessionFeedback.ProgressTrend? {
        Self.trend(history: historyOveralls, currentOverall: currentOverall)
    }

    /// The sparkline series: past overalls (oldest -> newest) plus this session's.
    static func trend(history: [Double], currentOverall: Int) -> SessionFeedback.ProgressTrend? {
        let series = history + [Double(currentOverall)]
        guard series.count >= 2 else { return nil }

        let recent = Array(series.suffix(7))
        let last = recent[recent.count - 1]
        let previous = recent[recent.count - 2]
        let percent = previous > 0 ? Int(((last - previous) / previous * 100).rounded()) : 0
        return .init(
            recentScores: recent,
            progressChange: percent,
            pointsChange: Int((last - previous).rounded())
        )
    }

    /// A past session's overall, computed with the SAME weighted formula as the
    /// current session (`SessionScorer.overall`), so "points from your last" and the
    /// progress line compare like with like.
    /// Content is saved as 0 when it wasn't scored (see `SessionScoreMapper`), so a 0
    /// is treated as "not scored" and left out instead of dragging the overall down.
    /// The history doesn't store each session's type, so past sessions are weighted
    /// with the current session's type.
    static func overall(of score: SessionSkillScore, speechType: SpeechType) -> Double {
        Double(SessionScorer.overall(for: score, speechType: speechType))
    }
}

/// Thrown by `withAnalysisTimeout` when the operation outlives its deadline.
private struct AnalysisTimeoutError: Error {}

/// Runs `operation`, but gives up after `seconds` so a single hung await — an on-device
/// LLM call or an offline Firestore read that never completes — can't pin the review
/// screen on the loading state forever. The losing child task is cancelled; if the
/// stuck work isn't cancellation-aware it keeps running orphaned, but the UI is freed.
private func withAnalysisTimeout<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw AnalysisTimeoutError()
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

/// Thrown by `withAnalysisTimeout` when the operation outlives its deadline.
private struct AnalysisTimeoutError: Error {}

/// Runs `operation`, but gives up after `seconds` so a single hung await — an on-device
/// LLM call or an offline Firestore read that never completes — can't pin the review
/// screen on the loading state forever. The losing child task is cancelled; if the
/// stuck work isn't cancellation-aware it keeps running orphaned, but the UI is freed.
private func withAnalysisTimeout<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw AnalysisTimeoutError()
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
