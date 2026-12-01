//
//  SessionGuidancePanel.swift
//  Sonora
//
//  Created by Shreeya Garg on 11/30/26.
//

//  Shows topic / side / round / who is speaking / countdown for a live session.
//

import SwiftUI

private enum Palette {
    static let purple   = Color(red: 80 / 255,  green: 78 / 255,  blue: 118 / 255)
    static let lavender = Color(red: 196 / 255, green: 195 / 255, blue: 227 / 255)
    static let green    = Color(red: 163 / 255, green: 181 / 255, blue: 101 / 255)
    static let ink      = Color(red: 36 / 255,  green: 36 / 255,  blue: 36 / 255)
}

struct SessionGuidancePanel: View {
    let mode: Session.Mode
    let prompt: String?
    let turns: [SessionTurn]
    let turnIndex: Int
    let turnStartedAt: Date
    let mySide: SessionSide
    let opponentName: String
    let onTimeUp: () -> Void
    let onSwitch: () -> Void

    @State private var questionIndex = 0

    private var turn: SessionTurn { turns[turnIndex] }
    private var isMyFloor: Bool { turn.floor == mySide }
    private var isLastTurn: Bool { turnIndex == turns.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if mode == .debate { debateHeader }
            progressBar
            banner
            timerCard
            if mode == .interview && !isMyFloor { questionsCard }
            if isMyFloor { switchButton }
        }
        // Restarts whenever the turn (or its start time) changes.
        .task(id: "\(turnIndex)-\(turnStartedAt.timeIntervalSince1970)") {
            let remaining = turn.duration - min(Date().timeIntervalSince(turnStartedAt), turn.duration)
            try? await Task.sleep(nanoseconds: UInt64(max(0, remaining) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            onTimeUp()
        }
    }

    // MARK: - Pieces

    private var debateHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DEBATE TOPIC")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(prompt ?? "Topic not set")
                .font(.headline)
                .foregroundStyle(Palette.ink)
            Text("You are \(mySide == .a ? "Affirmative" : "Negative")")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Palette.green)
                .foregroundStyle(Palette.ink)
                .clipShape(Capsule())
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.lavender.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(turns) { t in
                    Capsule()
                        .fill(t.id <= turnIndex ? Palette.purple : Palette.lavender.opacity(0.5))
                        .frame(height: 5)
                }
            }
            Text("\(mode == .debate ? "Round" : "Turn") \(turnIndex + 1) of \(turns.count) · \(turn.title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var banner: some View {
        let title = isMyFloor
            ? "Your turn · \(turn.floorLabel)"
            : "\(opponentName) · \(turn.floorLabel)"
        let role = isMyFloor ? turn.floorLabel : turn.otherLabel

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isMyFloor ? "mic.fill" : "ear.fill")
                Text(title).font(.headline)
            }
            Text("You are the \(role.lowercased()).")
                .font(.subheadline.weight(.semibold))
            Text(isMyFloor ? turn.floorTip : turn.otherTip)
                .font(.subheadline)
        }
        .foregroundStyle(isMyFloor ? Color.white : Palette.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isMyFloor ? Palette.purple : Palette.lavender.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var timerCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(turnStartedAt))
            let remaining = max(0, turn.duration - elapsed)
            let low = remaining <= 30

            VStack(spacing: 8) {
                Text(format(remaining))
                    .font(.system(size: 44, weight: .bold, design: .monospaced))
                    .foregroundStyle(low ? Color.red : Palette.ink)
                ProgressView(value: remaining, total: turn.duration)
                    .tint(low ? .red : Palette.purple)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Color.gray.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private var questionsCard: some View {
        let questions = SessionStructure.interviewQuestions
        return VStack(alignment: .leading, spacing: 8) {
            Text("SUGGESTED QUESTION")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(questions[questionIndex % questions.count])
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.ink)
            Button {
                questionIndex += 1
            } label: {
                Label("Next question", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(Palette.purple)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.green.opacity(0.25))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var switchButton: some View {
        Button(action: onSwitch) {
            Text(buttonTitle)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(Palette.purple)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.white)
                .overlay {
                    RoundedRectangle(cornerRadius: 6).stroke(Palette.purple, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
    }

    private var buttonTitle: String {
        if isLastTurn { return "Finish session" }
        switch mode {
        case .debate: return "I'm done · Next round"
        default:      return "I'm done · Switch roles"
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
