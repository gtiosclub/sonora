//
//  BadgeMedallion.swift
//  Sonora
//
//  The badge used everywhere a badge is shown (profile grid, badge details,
//  unlock popup). Each step up a ladder gets its own shape and its own solid
//  color; the thin border's metal (bronze → silver → gold → diamond) gives the rank.
//

import SwiftUI

struct BadgeMedallion: View {
    let badge: AchievementDefinition
    var earned = true
    var size: CGFloat = 56

    private var metal: BadgeMetal { BadgeMetal(rank: badge.rank) }
    private var shape: BadgeShape { BadgeShape(kind: .forRank(badge.rank)) }
    private var lineWidth: CGFloat { max(size * 0.04, 1.5) }
    private var emojiOffset: CGFloat { shape.kind == .shield ? -size * 0.03 : 0 }

    /// Soft light coming off the emoji: a pale halo that fades into the fill.
    /// Brighter at higher ranks.
    private var glow: some View {
        let strength = 0.5 + 0.35 * Double(min(badge.rank, 7)) / 7
        return Circle()
            .fill(RadialGradient(colors: [.white.opacity(strength), .white.opacity(strength * 0.4), .white.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size * 0.4))
            .frame(width: size * 0.8, height: size * 0.8)
    }

    var body: some View {
        ZStack {
            shape
                .fill(earned ? BadgePalette.color(for: badge) : Color(white: 0.9))
            shape
                .stroke(earned ? metal.color : Color(white: 0.78),
                        style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
            if earned {
                glow
                    .offset(y: emojiOffset)
                    .clipShape(shape)
            }
            Text(badge.emoji)
                .font(.system(size: size * 0.44))
                .grayscale(earned ? 0 : 1)
                .opacity(earned ? 1 : 0.4)
                .offset(y: emojiOffset)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if !earned {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: size * 0.3, height: size * 0.3)
                    .background(Circle().fill(Color(white: 0.6)))
                    .overlay(Circle().strokeBorder(ProfilePalette.softBeige, lineWidth: max(size * 0.03, 1.5)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Rank border

/// The border's color, two badges per step: bronze → silver → gold → diamond.
enum BadgeMetal: Int, Comparable {
    case bronze, silver, gold, diamond

    init(rank: Int) { self = BadgeMetal(rawValue: min(rank / 2, 3)) ?? .bronze }

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var name: String {
        switch self {
        case .bronze: "Bronze"
        case .silver: "Silver"
        case .gold: "Gold"
        case .diamond: "Diamond"
        }
    }

    var color: Color {
        switch self {
        case .bronze: Color(hex: 0xB07445)
        case .silver: Color(hex: 0x9AA0AB)
        case .gold: Color(hex: 0xD9A21B)
        case .diamond: Color(hex: 0x5FB8E0)
        }
    }
}

// MARK: - Fill colors

/// Solid fills, one color family per category: the color says what the badge is
/// for (drills green, sessions purple, streaks orange) and deepens with each rank.
enum BadgePalette {
    /// The lightest (first badge) and deepest (top badge) shade of each category.
    private static func range(for category: AchievementDefinition.Category) -> (light: UInt32, deep: UInt32) {
        switch category {
        case .drills: (0xE2ECBB, 0x98AF58)
        case .sessions: (0xDEDDF6, 0x8481CF)
        case .streak: (0xFFE4B5, 0xF5A05E)
        case .weeklyWins: (0xD6EBFB, 0x6AA9DE)
        }
    }

    /// Ranks past this one use the deepest shade.
    private static let topRank = 7

    static func color(for badge: AchievementDefinition) -> Color {
        let (light, deep) = range(for: badge.category)
        let t = Double(min(badge.rank, topRank)) / Double(topRank)
        func channel(_ hex: UInt32, _ shift: UInt32) -> Double { Double((hex >> shift) & 0xFF) / 255 }
        func mix(_ shift: UInt32) -> Double { channel(light, shift) + (channel(deep, shift) - channel(light, shift)) * t }
        return Color(red: mix(16), green: mix(8), blue: mix(0))
    }
}

// MARK: - Shapes

/// One shape per rank, so every step up a ladder looks different.
struct BadgeShape: Shape {
    enum Kind: CaseIterable {
        case circle, hexagon, shield, octagon, scallop, star, pentagon, burst

        static func forRank(_ rank: Int) -> Kind { allCases[min(max(rank, 0), allCases.count - 1)] }
    }

    let kind: Kind

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        switch kind {
        case .circle:
            return Path(ellipseIn: rect)
        case .hexagon:
            return polygon(c, radii: [r], sides: 6, rotation: 0)
        case .octagon:
            return polygon(c, radii: [r], sides: 8, rotation: .pi / 8)
        case .pentagon:
            // Flat top, point at the bottom.
            return polygon(c, radii: [r], sides: 5, rotation: .pi / 2)
        case .star:
            return polygon(c, radii: [r, r * 0.8], sides: 16, rotation: -.pi / 2)
        case .burst:
            return polygon(c, radii: [r, r * 0.87], sides: 24, rotation: -.pi / 2)
        case .scallop:
            var path = Path()
            let steps = 240
            for i in 0...steps {
                let a = Double(i) / Double(steps) * 2 * .pi
                let rr = r * (0.93 + 0.07 * cos(12 * a))
                let p = CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.closeSubpath()
            return path
        case .shield:
            let w = rect.width * 0.86, x0 = rect.midX - w / 2, x1 = rect.midX + w / 2
            let top = rect.minY + rect.height * 0.04
            var path = Path()
            path.move(to: CGPoint(x: x0, y: top + rect.height * 0.06))
            path.addQuadCurve(to: CGPoint(x: rect.midX, y: top),
                              control: CGPoint(x: rect.midX - w * 0.25, y: top))
            path.addQuadCurve(to: CGPoint(x: x1, y: top + rect.height * 0.06),
                              control: CGPoint(x: rect.midX + w * 0.25, y: top))
            path.addLine(to: CGPoint(x: x1, y: rect.minY + rect.height * 0.5))
            path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                              control: CGPoint(x: x1, y: rect.minY + rect.height * 0.85))
            path.addQuadCurve(to: CGPoint(x: x0, y: rect.minY + rect.height * 0.5),
                              control: CGPoint(x: x0, y: rect.minY + rect.height * 0.85))
            path.closeSubpath()
            return path
        }
    }

    /// A regular polygon; with two radii it alternates between them (a star).
    private func polygon(_ c: CGPoint, radii: [CGFloat], sides: Int, rotation: Double) -> Path {
        var path = Path()
        for i in 0..<sides {
            let a = rotation + Double(i) / Double(sides) * 2 * .pi
            let rr = radii[i % radii.count]
            let p = CGPoint(
                x: c.x + rr * CoreGraphics.cos(CGFloat(a)),
                y: c.y + rr * CoreGraphics.sin(CGFloat(a))
            )
            i == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }
}

#Preview("All badges") {
    ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            ForEach([AchievementDefinition.Category.drills, .sessions], id: \.self) { category in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 12) {
                    ForEach(AchievementCatalog.all.filter { $0.category == category }) {
                        BadgeMedallion(badge: $0, size: 60)
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 12) {
                ForEach(AchievementCatalog.streakBadges(heldTier: 40)) {
                    BadgeMedallion(badge: $0, earned: $0.target <= 30, size: 60)
                }
            }
            BadgeMedallion(badge: AchievementCatalog.all[15], size: 120)
        }
        .padding()
    }
    .background(ProfilePalette.softBeige)
}
