//
//  FeedbackStyle.swift
//  Sonora
//
//  Shared colors and building blocks for the session feedback flow
//  (summary screen + transcript / moments screen), matching the Figma redesign.
//

import SwiftUI

// MARK: - Colors

/// Colors sampled from the session-feedback Figma. Close to `HomeColor`, but the
/// greens are the darker olive used on the score card and skill bars.
enum FeedbackColor {
    static let background    = Color(hex: 0xFFFDF7)   // cream page
    static let card          = Color.white
    static let cardBorder    = Color(hex: 0xD3D2E6)   // soft lavender outline
    static let divider       = Color(hex: 0xE6E5EC)

    static let plum          = Color(hex: 0x504E73)   // titles, primary text
    static let plumSecondary = Color(hex: 0x6E6C8C)   // subtitles, timestamps
    static let lavender      = Color(hex: 0xC4C3E0)   // selected rows, timeline, chips
    static let lavenderLight = Color(hex: 0xEDECF5)   // small tags

    static let olive         = Color(hex: 0x8B9956)   // score card, good bars, sparkline
    static let oliveText     = Color(hex: 0x6F7B3F)
    static let yellow        = Color(hex: 0xF7DEA5)   // "needs work" bars, timeline highlight
    static let rustText      = Color(hex: 0xA0522D)   // "needs work" labels
    static let orange        = Color(hex: 0xE06D3F)   // CTAs, pins, links
    static let apricotFill   = Color(hex: 0xFCF8E4)   // advice box, encouragement card
    static let track         = Color(hex: 0xECEBF1)

    static let videoTop      = Color(hex: 0xF1F1F3)
    static let videoBottom   = Color(hex: 0x4B495C)
}

// MARK: - Time

extension TimeInterval {
    /// "hh:mm:ss", used for transcript row timestamps ("00:01:32").
    var asLongClock: String {
        let total = Int(rounded())
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}

// MARK: - Header

/// "‹ Session" back link, big plum title with Tuxley on the right, subtitle, divider.
struct FeedbackHeader: View {
    let title: String
    let subtitle: String
    var backTitle = "Session"
    /// Asset name of the mascot in the top right (the penguin with the "?" bubble).
    var mascotAsset = "Hmm"

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { dismiss() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                    Text(backTitle)
                        .font(.system(size: 13))
                }
                .foregroundStyle(FeedbackColor.plum)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to \(backTitle)")

            HStack(alignment: .center) {
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(FeedbackColor.plum)
                Spacer()
                TuxelyImage(name: mascotAsset)
                    .frame(width: 40, height: 44)
                    .accessibilityHidden(true)
            }

            Text(subtitle)
                .font(.system(size: 15))
                .foregroundStyle(FeedbackColor.plum)

            Rectangle()
                .fill(FeedbackColor.divider)
                .frame(height: 1)
        }
    }
}

// MARK: - Section title

struct FeedbackSectionTitle: View {
    let title: String
    var trailing: String? = nil

    init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(FeedbackColor.plum)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(FeedbackColor.orange)
            }
        }
    }
}

// MARK: - Card + buttons

private struct FeedbackCardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FeedbackColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(FeedbackColor.cardBorder, lineWidth: 1)
            )
    }
}

extension View {
    func feedbackCard(padding: CGFloat = 16) -> some View {
        modifier(FeedbackCardModifier(padding: padding))
    }
}

/// Big orange pill button ("Review Transcript", "Next moment · 2:41").
struct FeedbackPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                FeedbackColor.orange.opacity(configuration.isPressed ? 0.85 : 1),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
    }
}

/// Thin rounded bar used in the skill breakdown.
struct FeedbackBar: View {
    let progress: Double   // 0...1
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(FeedbackColor.track)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 6)
    }
}
