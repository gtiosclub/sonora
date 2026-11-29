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

    // Held in @State so the analysis survives view re-creations: the heavy pipeline
    // runs once in a Task the model owns, instead of being tied to (and cancelled
    // with) this view's .task.
    @State private var model = SessionReviewModel()

    var body: some View {
        // SessionFeedbackView owns the push to the transcript screen; we just feed it data.
        // No NavigationStack here: this screen is pushed onto the caller's stack
        // (ContentView), and a nested stack breaks the back button and pushes.
        // If you ever present it as a sheet instead, wrap it in a NavigationStack there.
        SessionFeedbackView(
            feedback: model.feedback ?? .loading(speechType: speechType),
            transcript: model.transcript,
            report: model.report,
            videoURL: videoURL
        )
        .task {
            model.start(videoURL: videoURL, savedTranscript: savedTranscript,
                        speechType: speechType, userID: userID)
        }
    }
}

/// Owns the analysis for one review screen. Runs at most once; keeps the expensive
/// pipeline off the view's lifecycle so navigation churn can't cancel and restart it.
@MainActor
@Observable
final class SessionReviewModel {
    /// Nil until the first result lands (the view shows the loading state meanwhile).
    private(set) var feedback: SessionFeedback?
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

    /// Past sessions' overall scores (oldest -> newest), fetched once to fill the
    /// Progress sparkline. Empty until loaded, or when there's no user / no history.
    private var historyOveralls: [Double] = []

    /// Kicks off loading once. Safe to call repeatedly (e.g. from a re-run `.task`).
    func start(videoURL: URL?, savedTranscript: Transcript?, speechType: SpeechType, userID: String?) {
        guard !started else { return }
        started = true
        // Unstructured Task owned by the model, so a cancelled view `.task` doesn't
        // abort the in-flight analysis.
        Task {
            await load(videoURL: videoURL, savedTranscript: savedTranscript,
                       speechType: speechType, userID: userID)
        }
    }

    private func load(
        videoURL: URL?,
        savedTranscript: Transcript?,
        speechType: SpeechType,
        userID: String?
    ) async {
        // Pull progress history first so the sparkline is populated on the first paint.
        if let userID {
            let scores = (try? await historyStore.history(forUserID: userID)) ?? []
            historyOveralls = scores.map { Self.overall(of: $0, speechType: speechType) }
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

        // Then upgrade with the live pipelines (audio + Deepgram + video + content LLM).
        guard let videoURL,
              let result = try? await analyzer.analyze(videoURL: videoURL, speechType: speechType)
        else { return }
        apply(result, speechType: speechType)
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
        let series = historyOveralls + [Double(currentOverall)]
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
    private static func overall(of score: SessionSkillScore, speechType: SpeechType) -> Double {
        let scores = SessionScores(
            engagement: score.engagement.score,
            confidence: score.confidence.score,
            clarity: score.clarity.score,
            content: score.content.score > 0 ? score.content.score : nil
        )
        return Double(SessionScorer.overall(for: scores, speechType: speechType))
    }
}
