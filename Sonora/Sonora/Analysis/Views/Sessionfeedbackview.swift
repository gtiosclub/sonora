import SwiftUI

// MARK: - Model

struct SkillMetric: Identifiable {
    let id = UUID()
    let name: String
    let progress: Double          // 0...1, how full the bar is
    let valueLabel: String        // e.g. "84", "Not scored yet"
    let barColor: Color
    let labelColor: Color
}

struct TimelineSegment: Identifiable {
    let id = UUID()
    let start: Double             // 0...1
    let end: Double               // 0...1
    let color: Color
}

struct ReviewMoment {
    let finding: Finding
    let timestamp: String         // e.g. "2:41"
    let message: String
    let position: Double          // 0...1 along the timeline
}

struct SessionFeedback {
    let sessionType: String       // "Interview"
    let duration: String          // "6 min 42 sec"
    let overallScore: Int
    /// Change vs the previous session. Nil = no previous session to compare to.
    let pointsChange: Int?
    let skills: [SkillMetric]
    /// Highlighted stretch(es) on the summary timeline, around the featured moment.
    let timeline: [TimelineSegment]
    /// The moment featured on the summary. Nil = nothing flagged.
    let moment: ReviewMoment?
    let momentCount: Int
    /// Overall scores, oldest -> newest, ending on this session. Fewer than 2 = no history.
    let recentScores: [Double]
    let progressChange: Int       // percent vs the previous session
    /// Coaching summary (SummaryGenerator). Shown as written feedback; empty when the
    /// on-device model wasn't available.
    var summary: String = ""
    var isLoading = false
}

// MARK: - Screen

/// Session feedback summary ("session summary" frame in Figma). Pushes the
/// transcript / moments screen from "Review Transcript" or "Review moment".
struct SessionFeedbackView: View {
    let feedback: SessionFeedback
    var transcript: Transcript = Transcript(words: [])
    var report: AnalysisReport = SpeechReportBuilder().buildReport(from: Transcript(words: []))
    var videoURL: URL? = nil
    /// Extra buttons under Progress (e.g. Share / Rematch when opened from Past sessions).
    var actions: AnyView? = nil
    /// Optional clarifying banner under the header (e.g. AI debates, which get solo
    /// delivery feedback rather than a head-to-head winner).
    var note: String? = nil

    @State private var showTranscript = false
    /// Moment to open the transcript screen on (Moments tab). Nil = Transcript tab.
    @State private var openMoment: Finding?
    /// Collapses a long coaching summary to a few lines until the reader expands it.
    @State private var summaryExpanded = false
    
    /// When both are set, the view checks for partner feedback about this user.
    var sessionID: String? = nil
    var userID: String? = nil
    @State private var partnerFeedback: PartnerFeedback?

    /// Turns on "Things to work on", with a quick drill for each weak skill. nil = hidden
    /// (the other debater's side, demo screens).
    var drillMode: Session.Mode? = nil
    /// The session being reviewed, saved with a drill started from here. Optional: the
    /// drill still compares against this screen's scores without it.
    var drillSession: Session? = nil
    /// The drill picked under "Things to work on"; pushes the drill screen.
    @State private var focusDrill: FocusDrill?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                FeedbackHeader(
                    title: "Session Feedback",
                    subtitle: "\(feedback.sessionType) · \(feedback.duration)"
                )
                if let note { noteBanner(note) }
                overallCard

                section("Skill Breakdown") { skillCard }
                if !workOn.isEmpty {
                    section("Things to Work On") { workOnCard }
                }
                if let partnerFeedback {
                    section("Partner Feedback") { PartnerFeedbackCard(feedback: partnerFeedback) }
                }
                if !feedback.summary.isEmpty {
                    section("Feedback") { feedbackSummaryCard }
                }
                section("Moments to Review") { momentCard }
                section("Progress") { progressCard }
                if let actions { actions }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(FeedbackColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: sessionID) {
            guard let sessionID, let userID else { return }
            partnerFeedback = await PartnerFeedbackStore.latest(sessionID: sessionID, aboutUserID: userID)
        }
        // Pinned above the home indicator; the scroll content insets itself.
        .safeAreaInset(edge: .bottom) {
            Button("Review Transcript") {
                openMoment = nil
                showTranscript = true
            }
            .buttonStyle(FeedbackPrimaryButtonStyle())
            .disabled(feedback.isLoading)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(
                LinearGradient(colors: [FeedbackColor.background.opacity(0), FeedbackColor.background],
                               startPoint: .top, endPoint: .center)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .navigationDestination(isPresented: $showTranscript) {
            SessionTranscriptView(
                transcript: transcript,
                report: report,
                videoURL: videoURL,
                sessionType: feedback.sessionType,
                durationText: feedback.duration,
                pointsChange: feedback.pointsChange,
                initialMoment: openMoment
            )
        }
        .navigationDestination(item: $focusDrill) { focus in
            DrillDetailView(focus: focus, session: drillSession)
        }
    }

    // MARK: Note banner

    private func noteBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(FeedbackColor.orange)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(FeedbackColor.plum)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard(cornerRadius: 14, tint: FeedbackColor.apricotFill)
    }

    // MARK: Overall

    private var overallCard: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Overall Score")
                    .font(.system(size: 18, weight: .semibold))
                Text(comparisonText)
                    .font(.system(size: 12))
                    .opacity(0.95)
            }
            Spacer(minLength: 12)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(feedback.isLoading ? "—" : "\(feedback.overallScore)")
                    .font(.system(size: 48, weight: .bold))
                Text("/100")
                    .font(.system(size: 15))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 20, tint: FeedbackColor.olive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Overall score \(feedback.overallScore) out of 100. \(comparisonText)")
    }

    private var comparisonText: String {
        if feedback.isLoading { return "Analyzing your session…" }
        let last = "from your last \(feedback.sessionType.lowercased())"
        guard let change = feedback.pointsChange else { return "Your first scored \(feedback.sessionType.lowercased())" }
        if change > 0 { return "↑ \(change) points \(last)" }
        if change < 0 { return "↓ \(-change) points \(last)" }
        return "Same score as your last \(feedback.sessionType.lowercased())"
    }

    // MARK: Feedback summary

    private var feedbackSummaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(feedback.summary)
                .font(.system(size: 14))
                .foregroundStyle(FeedbackColor.plum)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(summaryExpanded ? nil : 4)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isSummaryLong {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                } label: {
                    Text(summaryExpanded ? "Show less" : "Read more")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FeedbackColor.orange)
                }
                .buttonStyle(.plain)
                .accessibilityHint(summaryExpanded ? "Collapses the feedback" : "Shows the full feedback")
            }
        }
        .feedbackCard()
    }

    /// Only long summaries get a Read more / Show less toggle.
    private var isSummaryLong: Bool { feedback.summary.count > 220 }

    // MARK: Skills

    private var skillCard: some View {
        VStack(spacing: 18) {
            if feedback.skills.isEmpty {
                Text("Scoring your session…")
                    .font(.system(size: 14))
                    .foregroundStyle(FeedbackColor.plumSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(feedback.skills) { skill in
                VStack(spacing: 8) {
                    HStack {
                        Text(skill.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(FeedbackColor.plum)
                        Spacer()
                        Text(skill.valueLabel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(skill.labelColor)
                    }
                    FeedbackBar(progress: skill.progress, color: skill.barColor)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .feedbackCard()
    }

    // MARK: Things to work on

    /// This session's weak skills, each with what was noticed and a drill for it.
    private var workOn: [FocusDrill] {
        guard let drillMode, !feedback.isLoading else { return [] }
        return FocusDrill.recommendations(scores: report.scores, findings: report.findings, mode: drillMode)
    }

    private var workOnCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(workOn.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider().overlay(FeedbackColor.divider).padding(.vertical, 14)
                }
                workOnRow(item)
            }
        }
        .feedbackCard()
    }

    private func workOnRow(_ item: FocusDrill) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(item.skill.feedbackName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FeedbackColor.plum)
                Spacer()
                Text("\(item.sessionScore)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(item.sessionScore < 80 ? FeedbackColor.rustText : FeedbackColor.oliveText)
            }

            VStack(alignment: .leading, spacing: 4) {
                if item.evidence.isEmpty {
                    Text(item.sessionScore < 80
                         ? "Your lowest score this \(item.mode.title.lowercased())."
                         : "Already strong. A quick drill keeps it sharp.")
                } else {
                    ForEach(item.evidence.prefix(2), id: \.self) { Text($0) }
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(FeedbackColor.plumSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                focusDrill = item
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.kind.icon)
                    Text(item.buttonTitle)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FeedbackColor.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(FeedbackColor.apricotFill, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens a short drill on \(item.skill.displayName.lowercased()) where you can pick the prompt")
        }
    }

    // MARK: Moments

    private var momentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("TIMELINE")
                Spacer()
                if feedback.momentCount > 1 {
                    Text("\(feedback.momentCount) moments")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .tracking(0.5)
            .foregroundStyle(FeedbackColor.plumSecondary)

            SummaryTimeline(segments: feedback.timeline, markerPosition: feedback.moment?.position)
                .frame(height: 12)

            if let moment = feedback.moment {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(moment.timestamp)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(FeedbackColor.plum)
                    Text(moment.message)
                        .font(.system(size: 13))
                        .foregroundStyle(FeedbackColor.plum)
                }

                Button {
                    openMoment = moment.finding
                    showTranscript = true
                } label: {
                    Text("Review moment →")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FeedbackColor.orange)
                }
                .buttonStyle(.plain)
            } else {
                Text(feedback.isLoading ? "Looking for moments to review…" : "No moments flagged — nice work!")
                    .font(.system(size: 13))
                    .foregroundStyle(FeedbackColor.plum)
            }
        }
        .feedbackCard()
    }

    // MARK: Progress

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if feedback.recentScores.count >= 2 {
                HStack {
                    Text("LAST \(feedback.recentScores.count) SESSIONS")
                        .font(.system(size: 11, weight: .medium))
                        .tracking(0.5)
                        .foregroundStyle(FeedbackColor.plumSecondary)
                    Spacer()
                    Text("\(feedback.progressChange >= 0 ? "+" : "")\(feedback.progressChange)%")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(FeedbackColor.oliveText)
                }
                SparklineShape(values: feedback.recentScores)
                    .stroke(FeedbackColor.olive, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(height: 52)
                    .padding(.vertical, 4)
            } else {
                Text(feedback.isLoading
                     ? "Charting your progress…"
                     : "Not enough history yet. Complete more sessions to see your trend.")
                    .font(.system(size: 13))
                    .foregroundStyle(FeedbackColor.plumSecondary)
            }
        }
        .feedbackCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progressAccessibilityLabel)
    }

    private var progressAccessibilityLabel: String {
        if feedback.recentScores.count < 2, feedback.isLoading { return "Charting your progress" }
        guard feedback.recentScores.count >= 2 else { return "Not enough history yet" }
        let direction = feedback.progressChange >= 0 ? "up" : "down"
        return "Progress over last \(feedback.recentScores.count) sessions, \(direction) \(abs(feedback.progressChange)) percent"
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FeedbackSectionTitle(title)
            content()
        }
    }
}

// MARK: - Components

/// Lavender bar with yellow highlights and an orange dot on the featured moment.
struct SummaryTimeline: View {
    let segments: [TimelineSegment]
    let markerPosition: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(FeedbackColor.lavender)
                    .frame(height: 7)
                ForEach(segments) { seg in
                    Rectangle()
                        .fill(seg.color)
                        .frame(width: max((seg.end - seg.start) * w, 0), height: 7)
                        .offset(x: seg.start * w)
                }
                if let markerPosition {
                    Circle()
                        .fill(FeedbackColor.orange)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .frame(width: h, height: h)
                        .offset(x: min(max(markerPosition * w - h / 2, 0), w - h))
                }
            }
            .frame(height: h)
            .clipShape(Rectangle())
        }
        .accessibilityHidden(true)
    }
}

struct SparklineShape: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1, let lo = values.min(), let hi = values.max() else { return path }
        let range = max(hi - lo, 1)
        let step = rect.width / CGFloat(values.count - 1)
        for (i, v) in values.enumerated() {
            let point = CGPoint(x: CGFloat(i) * step,
                                y: rect.maxY - CGFloat((v - lo) / range) * rect.height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

// MARK: - Sample data + Preview

extension SessionFeedback {
    static let sample: SessionFeedback = {
        let finding = Finding(start: 161, duration: 30, message: "Rushed here (~205 wpm)", kind: .rushed)
        return SessionFeedback(
            sessionType: "Interview",
            duration: "6 min 42 sec",
            overallScore: 84,
            pointsChange: 8,
            skills: [
                SkillMetric(name: "Speaking clarity", progress: 0.86, valueLabel: "86",
                            barColor: FeedbackColor.olive, labelColor: FeedbackColor.oliveText),
                SkillMetric(name: "Confidence", progress: 0.88, valueLabel: "88",
                            barColor: FeedbackColor.olive, labelColor: FeedbackColor.oliveText),
                SkillMetric(name: "Engaging", progress: 0.57, valueLabel: "57",
                            barColor: FeedbackColor.yellow, labelColor: FeedbackColor.rustText),
            ],
            timeline: [TimelineSegment(start: 0.34, end: 0.5, color: FeedbackColor.yellow)],
            moment: ReviewMoment(finding: finding, timestamp: "2:41",
                                 message: "You sped up while giving your example.", position: 0.42),
            momentCount: 4,
            recentScores: [66, 65, 72, 70, 78, 84],
            progressChange: 15
        )
    }()
}

#Preview {
    NavigationStack {
        SessionFeedbackView(
            feedback: .sample,
            report: AnalysisReport(
                scores: SessionScores(engagement: 57, confidence: 88, clarity: 72, content: nil),
                summary: "",
                metrics: [],
                findings: [
                    Finding(start: 12, duration: 0, message: "Filler word: \"um\"", kind: .filler, term: "um"),
                    Finding(start: 40, duration: 0, message: "Filler word: \"um\"", kind: .filler, term: "um"),
                    Finding(start: 161, duration: 30, message: "Rushed here (~205 wpm)", kind: .rushed),
                ]
            ),
            drillMode: .interview
        )
    }
    .environment(AuthManager())
}
