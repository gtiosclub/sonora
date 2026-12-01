//
//  SonoraDesign.swift
//  Sonora
//
//  Created by Jocelyn Chen on 11/10/26.
//

import SwiftUI

// MARK: - Palette additions

extension ProfilePalette {
    static let sectionFill = Color(red: 246 / 255, green: 241 / 255, blue: 214 / 255)
    static let chipRose    = Color(red: 240 / 255, green: 205 / 255, blue: 205 / 255)
    static let cardFill    = Color.white
}

// MARK: - Display model shared by "my profile" and "other user's profile"

struct ProfileDisplayData: Equatable {
    var userId: String? = nil
    var displayName: String
    var pronouns: String
    var initials: String
    var drills: String
    var sessions: String
    var friends: String
    var level: String
    var xpProgress: String
    var streak: String
    /// Total time spent speaking in sessions and drills, e.g. "3.5h" or "40 min".
    var speakingTime: String = "–"
    var bio: String
}

// MARK: - Top bar / buttons

struct SonoraTopBar<Leading: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(ProfilePalette.deepPlum)
            HStack {
                leading
                Spacer()
                trailing
            }
        }
        .frame(minHeight: 48)
    }
}

/// Back chevron (or X) that dismisses the current screen.
struct BackButton: View {
    @Environment(\.dismiss) private var dismiss
    var systemImage = "chevron.left"

    var body: some View {
        Button { dismiss() } label: {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ProfilePalette.deepPlum)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(systemImage == "xmark" ? "Close" : "Back")
    }
}

/// Rounded-square outlined icon button (share / edit / bell / more in the Figma).
struct IconSquareButton: View {
    let systemImage: String
    let label: String
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(ProfilePalette.deepPlum)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10).fill(ProfilePalette.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ProfilePalette.deepPlum.opacity(0.5), lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 9 ? "9+" : "\(badge)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Capsule().fill(ProfilePalette.brightOrange))
                            .offset(x: 6, y: -6)
                    }
                }
        }
        .accessibilityLabel(badge > 0 ? "\(label), \(badge) pending" : label)
    }
}

// MARK: - Avatars

/// Small circular avatar for list rows. Swap the Text for the mascot image once users can pick one.
struct SmallAvatar: View {
    let initials: String
    var size: CGFloat = 44

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
            .foregroundStyle(ProfilePalette.deepPlum)
            .frame(width: size, height: size)
            .background(Circle().fill(ProfilePalette.lavender.opacity(0.6)))
            .overlay(Circle().strokeBorder(ProfilePalette.deepPlum.opacity(0.2), lineWidth: 1))
    }
}

// MARK: - Profile pieces

struct StatColumn: View {
    let title: String
    let value: String
    var action: (() -> Void)? = nil

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Shows your \(title.lowercased())")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 2) {
            Text(title).font(.subheadline)
            Text(value).font(.title2.weight(.bold))
        }
        .foregroundStyle(ProfilePalette.deepPlum)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Three stats in one lavender card (profile Figma): icon, label, value.
struct ProfileStatsCard: View {
    struct Stat {
        let icon: String
        let label: String
        let value: String
        /// Tapping the stat opens its list (e.g. Past drills). nil = not tappable.
        var action: (() -> Void)? = nil
    }

    let stats: [Stat]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { index, stat in
                if index > 0 { divider }
                cell(stat)
            }
        }
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: 0xEEEDF8)))
        .overlay(RoundedRectangle(cornerRadius: 18)
            .strokeBorder(ProfilePalette.deepPlum.opacity(0.6), lineWidth: 1))
    }

    private var divider: some View {
        Rectangle()
            .fill(ProfilePalette.deepPlum.opacity(0.35))
            .frame(width: 1, height: 64)
    }

    @ViewBuilder
    private func cell(_ stat: Stat) -> some View {
        if let action = stat.action {
            Button(action: action) { content(stat) }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityHint("Shows your \(stat.label.lowercased())")
        } else {
            content(stat)
        }
    }

    private func content(_ stat: Stat) -> some View {
        VStack(spacing: 6) {
            Image(systemName: stat.icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(ProfilePalette.deepPlum.opacity(0.75))
            Text(stat.label)
                .font(.system(size: 15))
                .foregroundStyle(ProfilePalette.deepPlum)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(stat.value)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ProfilePalette.primaryText)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// "Bio:" and the bio text in a white box (profile Figma).
struct ProfileBioCard: View {
    let bio: String
    /// Own profile with no bio: shows "Add a bio" and opens Edit profile.
    var onAdd: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bio:")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(ProfilePalette.deepPlum)
            Group {
                if bio.isEmpty, let onAdd {
                    Button(action: onAdd) {
                        Label("Add a bio", systemImage: "plus")
                            .font(.system(size: 16))
                            .foregroundStyle(ProfilePalette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(bio)
                        .font(.system(size: 16))
                        .foregroundStyle(ProfilePalette.primaryText)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 18).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color(hex: 0xC9C9D3), lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ProfileSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ProfilePalette.deepPlum)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SpeakingProgressCard: View {
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "chart.bar.fill").foregroundStyle(ProfilePalette.deepPlum)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speaking Progress").font(.subheadline.weight(.bold))
                    Text("Explore your skills and performance over time.")
                        .font(.caption2)
                        .foregroundStyle(ProfilePalette.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            Button(action: action) {
                Text("View My Progress →")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(ProfilePalette.calmGreen))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(ProfilePalette.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .strokeBorder(ProfilePalette.lavender, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

// MARK: - Shared profile body (used by my profile AND other users' profiles)

struct ProfileBody<Action: View>: View {
    let data: ProfileDisplayData
    var photo: UIImage? = nil
    var onFriendsTapped: (() -> Void)? = nil
    var onDrillsTapped: (() -> Void)? = nil
    var onSessionsTapped: (() -> Void)? = nil
    var onViewProgress: (() -> Void)? = nil
    /// Own profile: lets an empty bio open Edit profile. nil = someone else's profile.
    var onEditBio: (() -> Void)? = nil
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                if let photo {
                    ProfileAvatar(initials: data.initials, photo: photo)
                } else {
                    UserAvatar(userId: data.userId, size: 160) {
                        ProfileAvatar(initials: data.initials)
                    }
                }
                Text(data.displayName)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(ProfilePalette.deepPlum)
                    .padding(.top, 6)
            }

            HStack(spacing: 0) {
                StatColumn(title: "Level", value: data.level)
                StatColumn(title: "Streak", value: data.streak)
                StatColumn(title: "Friends", value: data.friends, action: onFriendsTapped)
            }

            action

            ProfileStatsCard(stats: [
                .init(icon: "figure.run", label: "Drills", value: data.drills, action: onDrillsTapped),
                .init(icon: "mic", label: "Sessions", value: data.sessions, action: onSessionsTapped),
                .init(icon: "clock", label: "Speaking Time", value: data.speakingTime),
            ])

            if !data.bio.isEmpty || onEditBio != nil {
                ProfileBioCard(bio: data.bio, onAdd: onEditBio)
            }

            if let onViewProgress {
                SpeakingProgressCard(action: onViewProgress)
            }
        }
    }
}

// MARK: - Form field used by Edit Profile

struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ProfilePalette.deepPlum)
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(ProfilePalette.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(ProfilePalette.deepPlum.opacity(0.35), lineWidth: 1))
        }
    }
}

// MARK: - Wrapping layout for topic chips

struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
