//
//  PostAttachmentPicker.swift
//  Sonora
//
//  Lets the post composer attach one of the user's sessions, drills or earned badges.
//

import SwiftUI

/// What can be attached to a post.
enum PostAttachmentKind: String, CaseIterable, Hashable {
    case session, drill, badge

    var title: String {
        switch self {
        case .session: "Session"
        case .drill: "Drill"
        case .badge: "Badge"
        }
    }

    var icon: String {
        switch self {
        case .session: "mic"
        case .drill: "target"
        case .badge: "rosette"
        }
    }
}

/// A sheet listing the user's past sessions, drills or earned badges. Picking one
/// hands back a draft (kind, pill and linked ID) for the composer to post with.
struct PostAttachmentPicker: View {
    let kind: PostAttachmentKind
    let onPick: (NewPost) -> Void

    private enum LoadState { case loading, loaded, failed }

    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState = .loading
    @State private var sessions: [Session] = []
    @State private var drills: [Drill] = []
    @State private var badges: [(badge: AchievementDefinition, earnedAt: Date?)] = []

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading:
                    ProgressView().tint(HomeColor.purple)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed:
                    message("Couldn't load your \(kind.title.lowercased())s.", retry: true)
                case .loaded where isEmpty:
                    message(emptyText, retry: false)
                case .loaded:
                    List { rows }
                        .listStyle(.plain)
                }
            }
            .background(HomeColor.background.ignoresSafeArea())
            .navigationTitle("Attach a \(kind.title.lowercased())")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    // MARK: Rows

    @ViewBuilder private var rows: some View {
        switch kind {
        case .session:
            ForEach(sessions) { session in
                pickRow(icon: "mic.fill",
                        title: session.displayPrompt,
                        subtitle: "\(session.mode.title) · \(session.detailLine)") {
                    let score = session.overallScore(for: auth.userID)
                    onPick(NewPost(content: "", kind: .sessionCompleted,
                                   snapshot: score.map { "\(session.mode.title) · \($0)/100" } ?? session.mode.title,
                                   sessionId: session.id))
                }
            }
        case .drill:
            ForEach(drills) { drill in
                pickRow(icon: drill.kindIcon,
                        title: drill.subSkill,
                        subtitle: "\(drill.mode.title) · \(drill.date.formatted(date: .abbreviated, time: .omitted))"
                            + (drill.recordingPath == nil ? "" : " · with recording")) {
                    onPick(NewPost(content: "", kind: .drillCompleted,
                                   snapshot: drill.postSnapshot,
                                   drillId: drill.id,
                                   recordingPath: drill.recordingPath,
                                   recordingIsVideo: drill.recordingIsVideo))
                }
            }
        case .badge:
            ForEach(badges, id: \.badge.id) { item in
                pickRow(emoji: item.badge.emoji,
                        title: item.badge.name,
                        subtitle: item.earnedAt.map { "Earned \($0.formatted(date: .abbreviated, time: .omitted))" }
                            ?? item.badge.description) {
                    onPick(NewPost(content: "", kind: .badgeEarned,
                                   snapshot: "\(item.badge.emoji) \(item.badge.name)",
                                   badgeId: item.badge.id))
                }
            }
        }
    }

    private func pickRow(icon: String? = nil, emoji: String? = nil, title: String, subtitle: String,
                         action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Group {
                    if let emoji {
                        Text(emoji).font(.system(size: 18))
                    } else if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HomeColor.purple)
                    }
                }
                .frame(width: 34, height: 34)
                .background(Color(hex: 0xEDEBF8), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }

    private func message(_ text: String, retry: Bool) -> some View {
        VStack(spacing: 10) {
            Tuxley(mood: .thinking)
                .frame(width: 52, height: 60)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(HomeColor.inactive)
                .multilineTextAlignment(.center)
            if retry {
                Button("Try again") { Task { await load() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HomeColor.purple)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Loading

    private var isEmpty: Bool {
        switch kind {
        case .session: sessions.isEmpty
        case .drill: drills.isEmpty
        case .badge: badges.isEmpty
        }
    }

    private var emptyText: String {
        switch kind {
        case .session: "No finished sessions yet."
        case .drill: "No finished drills yet."
        case .badge: "No badges earned yet. Keep practicing!"
        }
    }

    private func load() async {
        guard let userId = auth.userID else {
            state = .failed
            return
        }
        state = .loading
        do {
            switch kind {
            case .session:
                sessions = try await SessionHistoryService.fetchCompletedSessions(userID: userId)
            case .drill:
                drills = try await DrillCompletionService.completedDrills(userId: userId)
            case .badge:
                badges = try await Self.earnedBadges(userId: userId)
            }
            state = .loaded
        } catch {
            print("Loading \(kind.rawValue) attachments failed: \(error)")
            state = .failed
        }
    }

    /// Every badge the user holds, newest first: drill/session badges from their
    /// earned records, plus each streak tier up to the highest one reached.
    private static func earnedBadges(userId: String) async throws -> [(badge: AchievementDefinition, earnedAt: Date?)] {
        let earned = try await AchievementService.fetchEarned(userId: userId)
        let dates = Dictionary(earned.map { ($0.achievementId, $0.earnedAt) }, uniquingKeysWith: min)
        var list: [(badge: AchievementDefinition, earnedAt: Date?)] = AchievementCatalog.all
            .compactMap { def in dates[def.id].map { (def, $0) } }

        if let held = try? await StreakAchievementService.fetchStreakAchievement(userId: userId),
           let tier = StreakAchievementService.streakAchievement(for: held)?.target {
            for def in AchievementCatalog.streakBadges(heldTier: tier) where def.target <= tier {
                list.append((def, def.target == tier ? held.earnedAt : nil))
            }
        }
        return list.sorted { ($0.earnedAt ?? .distantPast) > ($1.earnedAt ?? .distantPast) }
    }
}

extension PostAttachmentKind: Identifiable {
    var id: Self { self }
}
