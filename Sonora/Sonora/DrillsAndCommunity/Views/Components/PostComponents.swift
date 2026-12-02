//
//  PostComponents.swift
//  Sonora
//

import SwiftUI




extension PostKind {
    /// What follows the name on a post: "Joe completed a drill".
    var action: String {
        switch self {
        case .manual: "shared an update"
        case .drillCompleted: "completed a drill"
        case .badgeEarned: "earned a badge"
        case .sessionCompleted: "finished a session"
        }
    }
}

/// "Just now", "5m ago", "2h ago", "3d ago". A post still waiting for its server time is "Just now".
func timeAgo(_ date: Date?, now: Date = Date()) -> String {
    guard let date else { return "Just now" }
    let seconds = max(0, Int(now.timeIntervalSince(date)))
    switch seconds {
    case ..<60: return "Just now"
    case ..<3600: return "\(seconds / 60)m ago"
    case ..<86_400: return "\(seconds / 3600)h ago"
    default: return "\(seconds / 86_400)d ago"
    }
}

/// Initials in a coloured circle ("Joe Shmow" → "JS").
struct InitialsAvatar: View {
    let name: String
    var size: CGFloat = 40
    var fill: Color = HomeColor.yellow

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.36, weight: .bold))
            .foregroundStyle(HomeColor.text)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
    }
}

/// The emoji options users can react with.
private let reactionEmojis = ["👏", "🔥", "💪", "❤️", "🎉", "😛","😘","😱","🫪"]

/// One post in the Friend activity feed.
struct PostCard: View {
    let post: Post
    let isMine: Bool
    let isCheered: Bool
    var onCheer: () -> Void
    var onComment: () -> Void
    var onDelete: () -> Void
    /// Opens the author's profile from their avatar or name. Nil = not tappable.
    var onAuthorTap: (() -> Void)? = nil

    @State private var confirmDelete = false
    @State private var showReactions = false
    /// The emoji this user picked (only remembered while the card is on screen).
    @State private var myEmoji: String?
    
    /// The card's background tint based on the post kind (and badge category).
    private var cardTint: Color {
        switch post.kind {
        case .sessionCompleted:
            return HomeColor.olive.opacity(0.25)
        case .drillCompleted:
            return HomeColor.lavender.opacity(0.4)
        case .badgeEarned:
            if let badge = lookupBadge() {
                switch badge.category {
                case .sessions: return HomeColor.olive.opacity(0.25)
                case .drills: return HomeColor.lavender.opacity(0.4)
                case .streak: return ProfilePalette.lightApricot.opacity(0.45)
                case .weeklyWins: return HomeColor.lavender.opacity(0.4)
                }
            }
            return ProfilePalette.lightApricot.opacity(0.45)
        case .manual:
            return ProfilePalette.lightApricot.opacity(0.45)
        }
    }

    /// Look up the badge definition from the catalog by the post's associated badge ID.
    private func lookupBadge() -> AchievementDefinition? {
        guard let badgeID = post.associatedBadgeID else { return nil }
        // Check regular badges first
        if let badge = AchievementCatalog.all.first(where: { $0.id == badgeID }) {
            return badge
        }
        // Check streak badges (dynamic IDs like "streak-5", "streak-10", etc.)
        if badgeID.hasPrefix("streak-"),
           let days = Int(badgeID.replacingOccurrences(of: "streak-", with: "")) {
            return AchievementCatalog.streakBadges(heldTier: days).first(where: { $0.id == badgeID })
        }
        return nil
    }

    private var authorHeaderContent: some View {
        HStack(alignment: .top, spacing: 12) {
            UserAvatar(userId: post.userId, size: 40) {
                InitialsAvatar(name: post.authorName)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(Text(isMine ? "You" : post.authorName).fontWeight(.semibold)) \(post.kind.action)")
                        .font(.system(size: 15))
                        .foregroundStyle(HomeColor.text)
                        .multilineTextAlignment(.leading)
                    if isMine {
                        Text("You")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(HomeColor.purple, in: Capsule())
                    }
                }
                Text(timeAgo(post.date))
                    .font(.caption)
                    .foregroundStyle(HomeColor.inactive)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var authorHeader: some View {
        if let onAuthorTap {
            Button(action: onAuthorTap) { authorHeaderContent }
                .buttonStyle(.plain)
                .accessibilityHint("Opens \(post.authorName)'s profile")
        } else {
            authorHeaderContent
        }
    }
    
    

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                authorHeader
                Spacer(minLength: 0)
                if isMine {
                    Menu {
                        Button("Delete post", systemImage: "trash", role: .destructive) {
                            confirmDelete = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(HomeColor.inactive)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("Post options")
                }
            }

            if !post.content.isEmpty {
                Text(post.content)
                    .font(.system(size: 15))
                    .foregroundStyle(HomeColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Badge posts: show the badge medallion with name underneath.
            if post.kind == .badgeEarned, let badgeDef = lookupBadge() {
                VStack(spacing: 8) {
                    BadgeMedallion(badge: badgeDef, size: 96)
                    Text(badgeDef.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } else if post.kind == .badgeEarned, let snapshot = post.snapshot, !snapshot.isEmpty {
                // Fallback if badge definition not found
                let parts = snapshot.split(separator: " ", maxSplits: 1)
                VStack(spacing: 8) {
                    if parts.count >= 2 {
                        Text(String(parts[0]))
                            .font(.system(size: 44))
                            .frame(width: 96, height: 96)
                            .background(HomeColor.yellow, in: Circle())
                        Text(String(parts[1]))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(HomeColor.purple)
                    } else {
                        Text(snapshot)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(HomeColor.purple)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } else if let snapshot = post.snapshot, !snapshot.isEmpty {
                Text(snapshot)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HomeColor.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(HomeColor.yellow, in: Capsule())
            }

            if let path = post.recordingPath {
                DrillRecordingPlayer(path: path, isVideo: post.recordingIsVideo ?? false)
            }

            // Reactions and action buttons on one line
            HStack(spacing: 8) {
                // Show your reaction when you've reacted
                if isCheered {
                    Text(myEmoji ?? "👏")
                        .font(.system(size: 14))
                        .frame(width: 28, height: 28)
                        .background(HomeColor.purple, in: Circle())
                }
                if post.commentCount > 0 {
                    Text("\(post.commentCount) comment\(post.commentCount == 1 ? "" : "s")")
                        .font(.system(size: 13))
                        .foregroundStyle(HomeColor.inactive)
                }

                Spacer()

                Button(action: onComment) {
                    Image(systemName: "bubble.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(HomeColor.purple)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(HomeColor.lavender.opacity(0.5), in: Capsule())
                }

                Button {
                    showReactions.toggle()
                } label: {
                    Text("React")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isCheered ? .white : HomeColor.purple)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(isCheered ? HomeColor.purple : HomeColor.lavender.opacity(0.5), in: Capsule())
                }
            }
            .buttonStyle(.plain)

            // Emoji reaction picker
            if showReactions {
                HStack(spacing: 0) {
                    ForEach(reactionEmojis, id: \.self) { emoji in
                        Button {
                            myEmoji = emoji
                            onCheer()
                            showReactions = false
                        } label: {
                            Text(emoji)
                                .font(.system(size: 28))
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 8)
                .background(HomeColor.lavender.opacity(0.3), in: RoundedRectangle(cornerRadius: 16))
                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .trailing)))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardTint, in: RoundedRectangle(cornerRadius: 18))
        .animation(.easeOut(duration: 0.2), value: showReactions)
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: onDelete)
        } message: {
            Text("This removes the post and its comments.")
        }
    }
}

// MARK: - Shared post service

/// The app's post service, set once in MainTabView so any screen (e.g. someone's
/// profile) can show posts without it being passed through every view.
/// nil (previews, Developer tools) = post sections are hidden.
extension EnvironmentValues {
    @Entry var postService: (any PostServicing)? = nil
    /// The app's friendship service (set in MainTabView), used when opening someone's profile.
    @Entry var friendshipService: (any FriendshipServicing)? = nil
}

/// Someone's profile, opened from the leaderboard or a post.
struct UserProfileDestination: View {
    let userId: String
    @Environment(\.friendshipService) private var friendshipService

    var body: some View {
        OtherUserProfileView(viewModel: OtherUserProfileViewModel(
            userId: userId, service: friendshipService ?? FriendshipService()))
    }
}

// MARK: - A user's posts on their profile

/// The "Posts" section on someone's profile. Friends see all of their posts;
/// anyone else sees only the ones shared with everyone.
struct UserPostsSection: View {
    let userId: String
    let isFriend: Bool

    @Environment(\.postService) private var postService
    @Environment(AuthManager.self) private var auth
    @State private var posts: [Post] = []
    @State private var isLoading = true
    @State private var failed = false
    @State private var commentsPost: Post?

    var body: some View {
        if let postService {
            ProfileSection(title: "Posts:") {
                VStack(alignment: .leading, spacing: 12) {
                    if isLoading {
                        ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity)
                    } else if failed {
                        Text("Couldn't load posts.")
                            .font(.footnote)
                            .foregroundStyle(HomeColor.inactive)
                    } else if posts.isEmpty {
                        Text(isFriend ? "No posts yet." : "No public posts yet.")
                            .font(.footnote)
                            .foregroundStyle(HomeColor.inactive)
                    } else {
                        ForEach(posts) { post in
                            PostCard(
                                post: post,
                                isMine: post.userId == auth.userID,
                                isCheered: auth.userID.map { post.cheers.contains($0) } ?? false,
                                onCheer: { Task { await toggleCheer(post, service: postService) } },
                                onComment: { commentsPost = post },
                                onDelete: { Task { await delete(post, service: postService) } }
                            )
                        }
                    }
                    if !isFriend && !isLoading && !failed {
                        Text("Only posts shared with everyone are shown. Add them as a friend to see the rest.")
                            .font(.caption)
                            .foregroundStyle(HomeColor.inactive)
                    }
                }
            }
            // Reloads when they become (or stop being) a friend, since that changes what's visible.
            .task(id: isFriend) { await load(postService) }
            .sheet(item: $commentsPost) { post in
                CommentsView(post: post, postService: postService, currentUserId: auth.userID) { delta in
                    if let i = posts.firstIndex(where: { $0.id == post.id }) {
                        posts[i].commentCount = max(0, posts[i].commentCount + delta)
                    }
                }
            }
        }
    }

    private func load(_ service: any PostServicing) async {
        do {
            posts = try await service.posts(by: userId)
            failed = false
        } catch {
            print("Loading posts for \(userId) failed: \(error)")
            failed = posts.isEmpty
        }
        isLoading = false
    }

    /// Removes the post straight away; puts it back if deleting fails.
    private func delete(_ post: Post, service: any PostServicing) async {
        guard let index = posts.firstIndex(where: { $0.id == post.id }) else { return }
        posts.remove(at: index)
        do {
            try await service.deletePost(id: post.id)
        } catch PostError.notFound {
            // Already gone.
        } catch {
            print("Deleting post \(post.id) failed: \(error)")
            posts.insert(post, at: min(index, posts.count))
        }
    }

    /// Updates the count straight away, then saves; undone if saving fails.
    private func toggleCheer(_ post: Post, service: any PostServicing) async {
        guard let uid = auth.userID else { return }
        let wasCheered = post.cheers.contains(uid)
        setCheer(postId: post.id, userId: uid, on: !wasCheered)
        do {
            _ = try await service.toggleCheer(postId: post.id)
        } catch {
            setCheer(postId: post.id, userId: uid, on: wasCheered)
        }
    }

    private func setCheer(postId: String, userId: String, on: Bool) {
        guard let i = posts.firstIndex(where: { $0.id == postId }) else { return }
        posts[i].cheers.removeAll { $0 == userId }
        if on { posts[i].cheers.append(userId) }
    }
}
