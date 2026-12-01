import SwiftUI

/// Transcript / moments screen of the session-feedback flow, reached from the
/// summary via "Review Transcript" (opens on the Transcript tab) or "Review moment"
/// (opens on the Moments tab with that moment selected).
///
/// Transcript tab: video, full transcript, a few moments to review, encouragement.
/// Moments tab: every flagged moment; picking one seeks the video, highlights the
/// words in the transcript, and shows coaching for it with a "Next moment" button.
struct SessionTranscriptView: View {

    enum FeedbackTab: String, CaseIterable { case transcript = "Transcript", moments = "Moments" }

    let transcript: Transcript
    let report: AnalysisReport
    var videoURL: URL?
    var sessionType: String = "Session"
    var durationText: String = ""
    /// Change in overall score vs the last session, for the encouragement card. Nil = no history.
    var pointsChange: Int? = nil
    /// Moment to open on. Non-nil opens the Moments tab with it selected.
    var initialMoment: Finding? = nil

    /// How many moments the Transcript tab previews before "See all".
    private let previewMomentCount = 3
    private let transcriptPaneHeight: CGFloat = 260
    private let momentsPaneHeight: CGFloat = 230

    @State private var tab: FeedbackTab = .transcript
    @State private var selectedFindingIndex: Int?
    /// Transcript row highlighted on the Transcript tab (tapped by the user).
    @State private var tappedSegmentID: Int?
    @State private var playback = PlaybackController()
    @State private var didSetUp = false

    private var findings: [Finding] { report.findings }

    private var segments: [TranscriptSegment] {
        Self.makeSegments(words: transcript.words, findings: findings)
    }

    private var selectedFinding: Finding? {
        selectedFindingIndex.flatMap { findings.indices.contains($0) ? findings[$0] : nil }
    }

    /// The transcript line currently being played, so the transcript can follow along
    /// with the video rather than only highlighting flagged-moment lines.
    private var playingSegmentID: Int? {
        segmentID(containing: playback.currentTime)
    }

    /// While the video plays, the highlight follows playback; when paused it stays on
    /// whatever the user tapped (Transcript tab) or the selected moment (Moments tab).
    private func highlightedSegment(fallback: Int?) -> Int? {
        playback.isPlaying ? (playingSegmentID ?? fallback) : fallback
    }

    private var transcriptDuration: TimeInterval {
        max(transcript.words.last?.end ?? 0, findings.map(\.start).max() ?? 0, 1)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                FeedbackHeader(
                    title: "Session Feedback",
                    subtitle: durationText.isEmpty ? sessionType : "\(sessionType) • \(durationText)"
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text("Video Playback")
                        .font(.system(size: 15))
                        .foregroundStyle(FeedbackColor.plum)
                    FeedbackVideoCard(
                        controller: playback,
                        findings: findings,
                        selectedStart: tab == .moments ? selectedFinding?.start : nil,
                        fallbackDuration: transcriptDuration,
                        onPinTap: { select($0, switchTab: true) }
                    )
                }

                tabPicker

                switch tab {
                case .transcript: transcriptTab
                case .moments: momentsTab
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(FeedbackColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: setUp)
        .onChange(of: videoURL) { _, url in playback.load(url) }
        .onDisappear { playback.pause() }
    }

    // MARK: - Tabs

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ForEach(FeedbackTab.allCases, id: \.self) { option in
                let isSelected = tab == option
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { switchTo(option) }
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 14, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(FeedbackColor.plum)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(isSelected ? FeedbackColor.lavender : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(FeedbackColor.card, in: Capsule())
        .overlay(Capsule().stroke(FeedbackColor.cardBorder, lineWidth: 1))
    }

    private var transcriptTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                FeedbackSectionTitle("Transcript")
                transcriptPane(highlightedSegmentID: highlightedSegment(fallback: tappedSegmentID), flagged: nil)
            }

            VStack(alignment: .leading, spacing: 10) {
                FeedbackSectionTitle("Moments to Review")
                momentsPreview
            }

            VStack(alignment: .leading, spacing: 10) {
                FeedbackSectionTitle("Progress")
                encouragementCard
            }
        }
    }

    private var momentsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                FeedbackSectionTitle("Moments")
                Text(findings.isEmpty
                     ? "No moments flagged — nice work!"
                     : "\(findings.count) moment\(findings.count == 1 ? "" : "s") · Select a timestamp to review")
                    .font(.system(size: 12))
                    .foregroundStyle(FeedbackColor.plumSecondary)
            }

            if !findings.isEmpty {
                momentsList

                VStack(alignment: .leading, spacing: 10) {
                    FeedbackSectionTitle(
                        "Transcript",
                        trailing: selectedFinding.map { "Selected · \($0.start.asClock)" }
                    )
                    transcriptPane(
                        highlightedSegmentID: highlightedSegment(
                            fallback: selectedFinding.flatMap { segmentID(containing: $0.start) }),
                        flagged: selectedFinding
                    )
                }

                if let selectedFinding, let index = selectedFindingIndex {
                    coachingCard(for: selectedFinding, index: index)
                }
            }
        }
    }

    // MARK: - Transcript pane

    private func transcriptPane(highlightedSegmentID: Int?, flagged: Finding?) -> some View {
        Group {
            if segments.isEmpty {
                Text("No transcript yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(FeedbackColor.plumSecondary)
                    .feedbackCard()
            } else {
                ScrollViewReader { proxy in
                    CappedScrollPane(maxHeight: transcriptPaneHeight) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(segments) { segment in
                                transcriptRow(segment,
                                              highlighted: segment.id == highlightedSegmentID,
                                              flagged: flagged)
                                    .id(segment.id)
                            }
                        }
                        .padding(8)
                    }
                    .background(FeedbackColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(FeedbackColor.cardBorder, lineWidth: 1)
                    )
                    .onAppear { scroll(proxy, to: highlightedSegmentID, animated: false) }
                    .onChange(of: highlightedSegmentID) { _, id in scroll(proxy, to: id, animated: true) }
                }
            }
        }
    }

    private func transcriptRow(_ segment: TranscriptSegment, highlighted: Bool, flagged: Finding?) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(segment.start.asLongClock)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(highlighted && flagged != nil ? FeedbackColor.orange : FeedbackColor.plumSecondary)
                .frame(width: 58, alignment: .leading)
                .padding(.top, 2)
            Text(rowText(segment, flagged: highlighted ? flagged : nil))
                .font(.system(size: 13))
                .foregroundStyle(FeedbackColor.plum)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(highlighted ? FeedbackColor.lavender : .clear,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { tapRow(segment) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Segment text, with the flagged word(s) underlined in orange.
    private func rowText(_ segment: TranscriptSegment, flagged: Finding?) -> AttributedString {
        let flaggedIndices = flagged.map { Self.flaggedWordIndices(for: $0, in: segment.words) } ?? []
        var result = AttributedString()
        for (i, word) in segment.words.enumerated() {
            var piece = AttributedString(word.text)
            if flaggedIndices.contains(i) {
                piece.foregroundColor = FeedbackColor.orange
                piece.underlineStyle = Text.LineStyle(pattern: .solid, color: FeedbackColor.orange)
                piece.font = .system(size: 13, weight: .semibold)
            }
            if i > 0 { result += AttributedString(" ") }
            result += piece
        }
        return result
    }

    // MARK: - Moments

    /// The first few moments, each with "Review moment" that jumps to the Moments tab.
    private var momentsPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if findings.isEmpty {
                Text("No moments flagged — nice work!")
                    .font(.system(size: 13))
                    .foregroundStyle(FeedbackColor.plum)
            } else {
                ForEach(Array(findings.prefix(previewMomentCount).enumerated()), id: \.offset) { _, finding in
                    Button { select(finding, switchTab: true) } label: {
                        HStack {
                            Text("\(finding.start.asClock) · \(finding.message)")
                                .font(.system(size: 13))
                                .foregroundStyle(FeedbackColor.plum)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("Review moment")
                                .font(.system(size: 12))
                                .foregroundStyle(FeedbackColor.orange)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if findings.count > previewMomentCount {
                    Button("See all \(findings.count) moments →") {
                        withAnimation(.easeInOut(duration: 0.2)) { switchTo(.moments) }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(FeedbackColor.orange)
                    .buttonStyle(.plain)
                }
            }
        }
        .feedbackCard()
    }

    private var momentsList: some View {
        ScrollViewReader { proxy in
            CappedScrollPane(maxHeight: momentsPaneHeight) {
                VStack(spacing: 2) {
                    ForEach(Array(findings.enumerated()), id: \.offset) { index, finding in
                        let isSelected = index == selectedFindingIndex
                        Button { select(finding, switchTab: false) } label: {
                            HStack {
                                Text("\(finding.start.asClock) · \(finding.message)")
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(FeedbackColor.plum)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(isSelected ? "Selected" : "Review moment")
                                    .font(.system(size: 12))
                                    .foregroundStyle(FeedbackColor.plum)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(isSelected ? FeedbackColor.lavender : .clear, in: Capsule())
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(8)
            }
            .background(FeedbackColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(FeedbackColor.cardBorder, lineWidth: 1)
            )
            .onAppear { if let i = selectedFindingIndex { proxy.scrollTo(i, anchor: .center) } }
            .onChange(of: selectedFindingIndex) { _, i in
                guard let i else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(i, anchor: .center) }
            }
        }
    }

    // MARK: - Coaching card

    private func coachingCard(for finding: Finding, index: Int) -> some View {
        let coaching = MomentCoaching(finding: finding, words: transcript.words)
        let next = findings.indices.contains(index + 1) ? findings[index + 1] : nil

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(FeedbackColor.orange).frame(width: 6, height: 6)
                    Text("Feedback at this moment")
                        .font(.system(size: 11))
                        .foregroundStyle(FeedbackColor.plumSecondary)
                }
                Spacer()
                Text(finding.start.asClock)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FeedbackColor.plum)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(FeedbackColor.lavenderLight, in: RoundedRectangle(cornerRadius: 6))
            }

            Text(coaching.title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(FeedbackColor.plum)

            Text(coaching.explanation)
                .font(.system(size: 14))
                .foregroundStyle(FeedbackColor.plum)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text("ADVICE")
                    .font(.system(size: 10, weight: .medium))
                    .tracking(0.5)
                    .foregroundStyle(FeedbackColor.plumSecondary)
                Text(coaching.advice)
                    .font(.system(size: 14))
                    .foregroundStyle(FeedbackColor.plum)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FeedbackColor.apricotFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(FeedbackColor.orange, lineWidth: 1)
            )

            if let next {
                Button { select(next, switchTab: false) } label: {
                    HStack {
                        Spacer()
                        Text("Next moment · \(next.start.asClock)")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(.horizontal, 18)
                }
                .buttonStyle(FeedbackPrimaryButtonStyle())
            } else {
                Text("That's the last moment — nice work reviewing!")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FeedbackColor.oliveText)
                    .frame(maxWidth: .infinity)
            }

            Button("Replay from \(finding.start.asClock)") {
                playback.seek(to: finding.start, play: true)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(FeedbackColor.orange)
            .frame(maxWidth: .infinity)
            .buttonStyle(.plain)
            .disabled(playback.player == nil)
        }
        .feedbackCard()
    }

    // MARK: - Encouragement

    private var encouragementCard: some View {
        HStack(alignment: .center, spacing: 14) {
            Tuxley(mood: .wave)
                .frame(width: 56, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Keep building on your practice")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x242424))
                Text(encouragementText)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: 0x515151))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FeedbackColor.apricotFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(FeedbackColor.orange, lineWidth: 1)
        )
    }

    private var encouragementText: String {
        let type = sessionType.lowercased()
        switch pointsChange {
        case let change? where change > 0:
            return "You're up \(change) points from your last \(type). Use your flagged moments to keep it going."
        case let change? where change < 0:
            return "A tougher one than last time. Replay your flagged moments and try one fix next session."
        default:
            return "Use feedback from flagged moments to guide your next session."
        }
    }

    // MARK: - Actions

    private func setUp() {
        playback.load(videoURL)
        guard !didSetUp else { return }
        didSetUp = true
        if let initialMoment, let index = findings.firstIndex(of: initialMoment) {
            tab = .moments
            selectedFindingIndex = index
            playback.seek(to: initialMoment.start, play: false)
        }
    }

    private func switchTo(_ newTab: FeedbackTab) {
        tab = newTab
        if newTab == .moments, selectedFindingIndex == nil, !findings.isEmpty {
            selectedFindingIndex = 0
            playback.seek(to: findings[0].start, play: false)
        }
    }

    /// Selects a moment and plays the video from it.
    private func select(_ finding: Finding, switchTab: Bool) {
        guard let index = findings.firstIndex(of: finding) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if switchTab { tab = .moments }
            selectedFindingIndex = index
        }
        playback.seek(to: finding.start, play: true)
    }

    private func tapRow(_ segment: TranscriptSegment) {
        if tab == .moments,
           let finding = findings.first(where: { segmentID(containing: $0.start) == segment.id }) {
            select(finding, switchTab: false)
            return
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            tappedSegmentID = tappedSegmentID == segment.id ? nil : segment.id
        }
        if tappedSegmentID == segment.id {
            playback.seek(to: segment.start, play: true)
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: Int?, animated: Bool) {
        guard let id else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// The segment containing the time, or the closest one by start if it falls in a gap.
    private func segmentID(containing time: TimeInterval) -> Int? {
        let all = segments
        if let containing = all.first(where: { time >= $0.start - 0.01 && time <= $0.end }) {
            return containing.id
        }
        return all.min { abs($0.start - time) < abs($1.start - time) }?.id
    }

    // MARK: - Helpers

    /// Indices (within `words`) of the word(s) a word-level finding is about:
    /// the filler, the hedge phrase, or the repeated phrase's first occurrence.
    static func flaggedWordIndices(for finding: Finding, in words: [TranscriptWord]) -> Set<Int> {
        switch finding.resolvedKind {
        case .filler, .hedge, .repetition:
            guard let first = words.firstIndex(where: { $0.start >= finding.start - 0.01 }) else { return [] }
            let count = finding.resolvedTerm?.split(separator: " ").count ?? 1
            return Set(first..<min(first + max(count, 1), words.count))
        default:
            return []
        }
    }

    /// Groups transcript words into readable segments (new segment on a pause gap,
    /// after sentence-ending punctuation, or after a max run of words) and attaches
    /// any findings that fall in each range.
    static func makeSegments(words: [TranscriptWord], findings: [Finding]) -> [TranscriptSegment] {
        guard !words.isEmpty else { return [] }

        let gapThreshold: TimeInterval = 0.6
        let maxWords = 14

        var segments: [TranscriptSegment] = []
        var current: [TranscriptWord] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let inRange = findings.filter { $0.start >= first.start - 0.01 && $0.start <= last.end }
            segments.append(
                TranscriptSegment(id: segments.count, start: first.start, end: last.end,
                                  words: current, findings: inRange)
            )
            current = []
        }

        for word in words {
            if let prev = current.last {
                let endsSentence = [".", "?", "!"].contains { prev.text.hasSuffix($0) }
                if word.start - prev.end > gapThreshold || current.count >= maxWords || endsSentence {
                    flush()
                }
            }
            current.append(word)
        }
        flush()
        return segments
    }
}

/// A scroll view that hugs its content until the content is taller than
/// `maxHeight`, then scrolls. Needed because a ScrollView inside the page's
/// ScrollView would otherwise collapse or take a fixed height.
struct CappedScrollPane<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: PaneHeightKey.self, value: geo.size.height)
                    }
                )
        }
        .frame(height: min(contentHeight, maxHeight))
        .onPreferenceChange(PaneHeightKey.self) { contentHeight = $0 }
    }
}

/// Carries a pane's measured content height up to its scroll view.
private struct PaneHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// One line of the transcript: a run of words with any findings that landed inside it.
/// `id` is the line's position, so it stays stable between view updates.
struct TranscriptSegment: Identifiable {
    let id: Int
    let start: TimeInterval
    let end: TimeInterval
    let words: [TranscriptWord]
    let findings: [Finding]

    var text: String { words.map(\.text).joined(separator: " ") }
}

#Preview {
    let words: [TranscriptWord] = [
        .init(text: "Good", start: 80.0, end: 80.3, confidence: 0.99),
        .init(text: "morning", start: 80.3, end: 80.7, confidence: 0.99),
        .init(text: "everyone.", start: 80.7, end: 81.2, confidence: 0.98),
        .init(text: "How", start: 92.0, end: 92.2, confidence: 0.97),
        .init(text: "did", start: 92.2, end: 92.4, confidence: 0.97),
        .init(text: "you", start: 92.4, end: 92.5, confidence: 0.97),
        .init(text: "all", start: 92.5, end: 92.7, confidence: 0.97),
        .init(text: "spend", start: 92.7, end: 93.0, confidence: 0.97),
        .init(text: "your", start: 93.0, end: 93.2, confidence: 0.97),
        .init(text: "um", start: 93.3, end: 93.6, confidence: 0.8),
        .init(text: "weekend?", start: 93.7, end: 94.2, confidence: 0.96),
        .init(text: "Did", start: 106.0, end: 106.2, confidence: 0.95),
        .init(text: "you", start: 106.2, end: 106.3, confidence: 0.95),
        .init(text: "go", start: 106.3, end: 106.5, confidence: 0.97),
        .init(text: "hiking", start: 106.5, end: 106.9, confidence: 0.96),
        .init(text: "maybe?", start: 107.0, end: 107.4, confidence: 0.96),
    ]
    let transcript = Transcript(words: words)
    let report = SessionAnalyzer().score(transcript: transcript, speechType: .interview).report
    return NavigationStack {
        SessionTranscriptView(transcript: transcript, report: report,
                              sessionType: "Interview", durationText: "6 min 32 sec",
                              initialMoment: report.findings.first)
    }
}
