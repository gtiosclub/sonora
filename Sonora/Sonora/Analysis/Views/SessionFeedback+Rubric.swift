//
//  SessionFeedback+Rubric.swift
//  Sonora
//
//  Bridges the rubric scoring output (SessionAnalyzer.Result) into the display
//  model SessionFeedbackView (the summary screen) renders.
//

import SwiftUI

extension SessionFeedback {

    /// Real progress data pulled from past sessions, used to fill the sparkline and
    /// the "points vs last session" line. Nil when there's no history to compare to.
    struct ProgressTrend {
        let recentScores: [Double]   // oldest -> newest, ends on the current session
        let progressChange: Int      // percent change vs the previous session
        let pointsChange: Int        // absolute overall change vs the previous session
    }

    /// Shown while the pipelines are still running.
    static func loading(speechType: SpeechType) -> SessionFeedback {
        SessionFeedback(
            sessionType: speechType.rawValue.capitalized,
            duration: "—",
            overallScore: 0,
            pointsChange: nil,
            skills: [],
            timeline: [],
            moment: nil,
            momentCount: 0,
            recentScores: [],
            progressChange: 0,
            isLoading: true
        )
    }

    /// Builds the summary screen from an analysis result. Shows the four rubric
    /// categories as skill bars; Content reads "Not scored yet" when the on-device
    /// LLM isn't available.
    static func make(
        _ result: SessionAnalyzer.Result,
        speechType: SpeechType,
        trend: ProgressTrend? = nil
    ) -> SessionFeedback {
        let scores = result.report.scores
        let skills = [
            categoryBar("Speaking clarity", scores.clarity),
            categoryBar("Confidence", scores.confidence),
            categoryBar("Engagement", scores.engagement),
            scores.content.map { categoryBar("Content", $0) }
                ?? pendingBar("Content", label: ContentScorer.unavailabilityMessage ?? "Not scored yet")
        ]

        // Prefer the analyzed clip's real length; fall back to the last transcribed word
        // only when it's missing (e.g. a rebuilt/offline Result with no media duration).
        let duration = max(result.duration, result.transcript.words.last?.end ?? 0, 1)
        let findings = result.report.findings

        var moment: ReviewMoment?
        var timeline: [TimelineSegment] = []
        if let featured = featuredFinding(in: findings) {
            let start = min(max(featured.start / duration, 0), 1)
            // Highlight the moment's stretch, at least 6% wide so it's visible.
            let width = max(featured.duration / duration, 0.06)
            let lo = max(start - (featured.duration > 0 ? 0 : width / 2), 0)
            let hi = min(lo + width, 1)
            timeline = [TimelineSegment(start: lo, end: hi, color: FeedbackColor.yellow)]
            moment = ReviewMoment(
                finding: featured,
                timestamp: featured.start.asClock,
                message: featured.message,
                position: start
            )
        }

        return SessionFeedback(
            sessionType: speechType.rawValue.capitalized,
            duration: duration.asSpoken,
            overallScore: result.overall,
            pointsChange: trend?.pointsChange,
            skills: skills,
            timeline: timeline,
            moment: moment,
            momentCount: findings.count,
            recentScores: trend?.recentScores ?? [],
            progressChange: trend?.progressChange ?? 0,
            summary: result.report.summary
        )
    }

    // MARK: - Helpers

    /// The moment to feature on the summary: the earliest one of the most important
    /// kind present, so a pace or eye-contact issue beats a single "um".
    static func featuredFinding(in findings: [Finding]) -> Finding? {
        let priority: [Finding.Kind] = [
            .rushed, .lookAway, .pause, .posture, .hedge, .repetition, .mumble, .volume, .filler, .lowEyeContact, .other
        ]
        for kind in priority {
            if let match = findings.filter({ $0.resolvedKind == kind }).min(by: { $0.start < $1.start }) {
                return match
            }
        }
        return nil
    }

    private static func categoryBar(_ name: String, _ value: Int) -> SkillMetric {
        let good = value >= 80
        return SkillMetric(
            name: name,
            progress: Double(value) / 100,
            valueLabel: "\(value)",
            barColor: good ? FeedbackColor.olive : FeedbackColor.yellow,
            labelColor: good ? FeedbackColor.oliveText : FeedbackColor.rustText
        )
    }

    private static func pendingBar(_ name: String, label: String = "Not scored yet") -> SkillMetric {
        SkillMetric(
            name: name,
            progress: 0,
            valueLabel: label,
            barColor: FeedbackColor.track,
            labelColor: FeedbackColor.plumSecondary
        )
    }
}
