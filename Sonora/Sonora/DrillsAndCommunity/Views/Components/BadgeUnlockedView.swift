//
//  BadgeUnlockedView.swift
//  Sonora
//

import SwiftUI

struct BadgeUnlockedView: View {
    let badge: AchievementDefinition
    var xpEarned: Int = 0
    var onViewBadge: () -> Void = {}
    var onKeepGoing: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 20) {
                Tuxley(mood: .wave)
                    .frame(width: 140, height: 168)

                badgeRibbon

                if xpEarned > 0 {
                    xpPill
                }

                Text("Badge Unlocked!")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(HomeColor.text)

                Text(badge.name)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(HomeColor.purple)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(HomeColor.lavender.opacity(0.5), in: Capsule())

                Text(badge.description)
                    .font(.subheadline)
                    .foregroundStyle(HomeColor.inactive)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                VStack(spacing: 12) {
                    Button(action: onViewBadge) {
                        Text("View Badge")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(HomeColor.orange, in: RoundedRectangle(cornerRadius: 16))
                    }

                    Button(action: onKeepGoing) {
                        Text("Keep Going")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(HomeColor.purple)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(HomeColor.purple, lineWidth: 2)
                            )
                    }
                }
                .padding(.top, 8)
            }
            .padding(28)
            .background(.white, in: RoundedRectangle(cornerRadius: 28))
            .overlay(
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(HomeColor.lavender, lineWidth: 2)
            )
            .padding(.horizontal, 24)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.4).ignoresSafeArea())
    }

    private var badgeRibbon: some View {
        Text(badge.emoji)
            .font(.system(size: 48))
            .frame(width: 80, height: 80)
            .background(
                Circle()
                    .fill(HomeColor.yellow)
                    .overlay(Circle().strokeBorder(HomeColor.orange.opacity(0.3), lineWidth: 2))
            )
    }

    private var xpPill: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(HomeColor.olive)
            Text("+\(xpEarned) XP")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(HomeColor.olive)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(HomeColor.olive.opacity(0.12), in: Capsule())
    }
}

#Preview {
    BadgeUnlockedView(
        badge: AchievementDefinition(
            id: "drills_5", name: "7 Day Streak",
            description: "You practiced 7 days in a row.",
            emoji: "📅", artworkName: "",
            category: .streak, target: 7
        ),
        xpEarned: 50,
        onKeepGoing: {}
    )
}
