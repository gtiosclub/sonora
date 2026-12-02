//
//  HistoryComponentView.swift
//  Sonora
//
//  Created by Shreeya Garg on 12/2/26.
//


import SwiftUI

/// Count pill under the title. Same look as the stat pills on Home.
struct HistoryCountPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(HomeColor.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .glassEffect(.regular.tint(tint), in: .capsule)
    }
}

/// Tuxley + message. Used for the empty and error states of both lists.
struct HistoryMessageCard: View {
    let mood: TuxleyMood
    let message: String
    var onRetry: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 14) {
            Tuxley(mood: mood)
                .frame(width: 52, height: 60)
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(HomeColor.inactive)
                    .fixedSize(horizontal: false, vertical: true)
                if let onRetry {
                    Button("Try again", action: onRetry)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HomeColor.purple)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 18, tint: Color(hex: 0xFFF3D6))
    }
}

/// One row: leading badge, text column, trailing date, chevron.
/// Wrap it in a Button/NavigationLink and apply `.glassCard(...)` to that.
struct HistoryRowLayout<Leading: View, Content: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            content
            Spacer(minLength: 8)
            trailing
            Image(systemName: "chevron.right")
                .font(.caption2.bold())
                .foregroundStyle(HomeColor.inactive)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Right-aligned "Today / Nov 30, 2026" pair used in every row.
struct HistoryDateLabel: View {
    let date: Date

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(date.historyDayText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HomeColor.purple)
            Text(date.historyFullDate)
                .font(.caption2)
                .foregroundStyle(HomeColor.inactive)
        }
    }
}

extension Date {
    var historyDayText: String {
        if Calendar.current.isDateInToday(self) { return "Today" }
        if Calendar.current.isDateInYesterday(self) { return "Yesterday" }
        if let days = Calendar.current.dateComponents([.day], from: self, to: .now).day, days < 7 {
            return formatted(.dateTime.weekday(.wide))
        }
        return formatted(.dateTime.month(.abbreviated).day())
    }

    var historyFullDate: String {
        formatted(.dateTime.month(.abbreviated).day().year())
    }
}
