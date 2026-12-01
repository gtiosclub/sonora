//
//  BadgeDetailView.swift
//  Sonora
//

import SwiftUI

/// Opened by tapping a badge on the profile: what it takes to earn it, how close the
/// user is, and when they earned it. Earned badges can be shared from here.
struct BadgeDetailView: View {
    let badge: AchievementDefinition
    let earned: Bool
    /// When it was earned, if known (nil for older streak tiers, which only keep
    /// the date of the highest one).
    let earnedAt: Date?
    /// The user's current total for this badge's category (drills, sessions, streak days).
    let progress: Int
    /// nil = sharing isn't available here.
    var postService: (any PostServicing)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var showShare = false
    @State private var posted = false

    var body: some View {
        VStack(spacing: 18) {
            BadgeMedallion(badge: badge, earned: earned, size: 120)
                .padding(.top, 28)

            VStack(spacing: 6) {
                Text(badge.name)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                Text("\(BadgeMetal(rank: badge.rank).name) · \(categoryName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ProfilePalette.secondaryText)
                Text(statusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(earned ? ProfilePalette.calmGreen : ProfilePalette.secondaryText)
            }

            VStack(alignment: .leading, spacing: 10) {
                Label("How to earn it", systemImage: "target")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ProfilePalette.secondaryText)
                Text(howToEarn)
                    .font(.body)
                    .foregroundStyle(ProfilePalette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if !earned {
                    ProgressView(value: Double(min(progress, badge.target)), total: Double(badge.target))
                        .tint(ProfilePalette.calmGreen)
                    Text("\(min(progress, badge.target)) of \(badge.target) \(unit(badge.target))")
                        .font(.caption)
                        .foregroundStyle(ProfilePalette.secondaryText)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(ProfilePalette.cardFill))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(ProfilePalette.lavender, lineWidth: 1))

            Spacer(minLength: 0)

            if earned, postService != nil {
                Button {
                    showShare = true
                } label: {
                    Label(posted ? "Shared" : "Share this badge",
                          systemImage: posted ? "checkmark" : "square.and.arrow.up")
                }
                .buttonStyle(DrillPrimaryButtonStyle())
                .disabled(posted)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ProfilePalette.softBeige.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(ProfilePalette.cardFill))
            }
            .accessibilityLabel("Close")
            .padding(14)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showShare) {
            if let postService {
                NewPostView(
                    postService: postService,
                    title: "Share badge",
                    draft: NewPost(content: "", kind: .badgeEarned,
                                   snapshot: "\(badge.emoji) \(badge.name)", badgeId: badge.id)
                ) { _ in posted = true }
            }
        }
    }

    private var statusText: String {
        guard earned else { return "Not earned yet" }
        guard let earnedAt else { return "Earned" }
        return "Earned \(earnedAt.formatted(date: .long, time: .omitted))"
    }

    private var categoryName: String {
        switch badge.category {
        case .drills: "Drill badge"
        case .sessions: "Session badge"
        case .streak: "Streak badge"
        case .weeklyWins: "Weekly win badge"
        }
    }

    private var howToEarn: String {
        switch badge.category {
        case .drills:
            "Complete \(badge.target) drill\(badge.target == 1 ? "" : "s"). Any drill counts, from the Practice tab or a suggested drill."
        case .sessions:
            "Finish \(badge.target) practice session\(badge.target == 1 ? "" : "s") (interview, debate or speech)."
        case .streak:
            "Do at least one drill a day for \(badge.target) days in a row. Once earned, it's yours for good, even if your streak breaks."
        case .weeklyWins:
            "Top your friends' weekly XP leaderboard \(badge.target) time\(badge.target == 1 ? "" : "s")."
        }
    }

    private func unit(_ n: Int) -> String {
        switch badge.category {
        case .drills: n == 1 ? "drill" : "drills"
        case .sessions: n == 1 ? "session" : "sessions"
        case .streak: n == 1 ? "day" : "days"
        case .weeklyWins: n == 1 ? "win" : "wins"
        }
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        BadgeDetailView(badge: AchievementCatalog.all[2], earned: false, earnedAt: nil, progress: 2,
                        postService: MockPostService())
    }
}
