//
//  DebateReviewView.swift
//  Sonora
//

import SwiftUI

/// Debate feedback: a winner banner, a toggle between the two debaters, and the
/// standard per-person feedback below for whichever side is selected.
struct DebateReviewView: View {
    let report: DebateReport
    let currentUserID: String
    /// Per-side downloaded clips for playback, keyed by userID. Empty on a cached
    /// re-open (no re-download), in which case the video player is just empty.
    var videoURLs: [String: URL] = [:]
    /// Dismisses the whole flow.
    var onFinish: () -> Void = {}
    var sessionID: String? = nil
    /// The debate session, saved with a drill started from "Things to work on".
    var session: Session? = nil

    @State private var selected: Int

    init(report: DebateReport, currentUserID: String,
         videoURLs: [String: URL] = [:], sessionID: String? = nil, session: Session? = nil,
         onFinish: @escaping () -> Void = {}) {
        self.report = report
        self.currentUserID = currentUserID
        self.videoURLs = videoURLs
        self.sessionID = sessionID
        self.session = session
        self.onFinish = onFinish
        _selected = State(initialValue: report.sides.firstIndex { $0.userID == currentUserID } ?? 0)
    }

    private var sides: [DebateReport.Side] { report.sides }

    var body: some View {
        VStack(spacing: 0) {
            header
            if sides.indices.contains(selected) {
                let side = sides[selected]
                SessionFeedbackView(
                    feedback: feedback(for: side),
                    transcript: side.transcript,
                    report: side.report,
                    videoURL: videoURLs[side.userID],
                    sessionID: side.userID == currentUserID ? sessionID : nil,
                    userID: side.userID == currentUserID ? currentUserID : nil,
                    // Drills only for your own side, not the opponent's.
                    drillMode: side.userID == currentUserID ? .debate : nil,
                    drillSession: side.userID == currentUserID ? session : nil
                )
                .id(side.userID)   // rebuild the summary when switching debaters
            }
        }
        .background(FeedbackColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Debate results")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(FeedbackColor.plum)
                Spacer()
                Button(action: onFinish) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(FeedbackColor.plum)
                        .frame(width: 32, height: 32)
                        .background(FeedbackColor.lavenderLight, in: Circle())
                }
                .accessibilityLabel("Close")
            }
            winnerBanner
            debaterToggle
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private var winnerBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: report.winnerUserID == nil ? "equal.circle.fill" : "trophy.fill")
                .font(.system(size: 22))
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 3) {
                Text(winnerTitle)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text(report.rationale)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 16, tint: FeedbackColor.olive)
        .accessibilityElement(children: .combine)
    }

    private var winnerTitle: String {
        guard let winner = report.winnerUserID else { return "Too close to call" }
        return winner == currentUserID ? "You won this debate" : "\(label(for: winner)) won this debate"
    }

    private var debaterToggle: some View {
        HStack(spacing: 4) {
            ForEach(Array(sides.enumerated()), id: \.offset) { index, side in
                let isSelected = index == selected
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { selected = index }
                } label: {
                    HStack(spacing: 6) {
                        Text(label(for: side.userID))
                        if report.winnerUserID == side.userID {
                            Image(systemName: "trophy.fill").font(.system(size: 11))
                        }
                    }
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

    private func label(for userID: String) -> String {
        if userID == currentUserID { return "You" }
        let name = report.side(for: userID)?.displayName ?? ""
        return name.isEmpty ? "Opponent" : name
    }

    private func feedback(for side: DebateReport.Side) -> SessionFeedback {
        let result = SessionAnalyzer.Result(transcript: side.transcript,
                                            report: side.report, overall: side.overall)
        return .make(result, speechType: .debate)
    }
}
