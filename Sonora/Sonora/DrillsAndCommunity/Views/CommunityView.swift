//
//  CommunityView.swift
//  Sonora
//

import SwiftUI

/// The Community tab: a friends leaderboard (XP this week) and the friend activity feed.
struct CommunityView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.friendshipService) private var friendshipService
    @State private var viewModel: CommunityViewModel
    @State private var showComposer = false
    @State private var commentsPost: Post?
    /// Someone's profile opened from a post (nil = none open).
    @State private var profileUserId: String?
    @State private var showAddFriend = false
    @State private var showFriendRequests = false
    /// People waiting on the user to accept or decline their friend request.
    @State private var incomingRequests: [FriendSummary] = []

    init(postService: any PostServicing) {
        _viewModel = State(initialValue: CommunityViewModel(postService: postService))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ZStack {
                    Text("Community")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(HomeColor.purple)
                    HStack(spacing: 8) {
                        Spacer()
                        if friendshipService != nil {
                            IconSquareButton(systemImage: "bell", label: "Friend requests",
                                             badge: incomingRequests.count) { showFriendRequests = true }
                        }
                        IconSquareButton(systemImage: "person.badge.plus", label: "Add friends") {
                            showAddFriend = true
                        }
                    }
                }
                .padding(.top, 8)

                if !incomingRequests.isEmpty {
                    friendRequestBanner
                }

                leaderboardSection
                activitySection
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(HomeColor.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: auth.userID) {
            await loadRequests()
            if let userId = auth.userID { await viewModel.load(userId: userId) }
        }
        .refreshable {
            await loadRequests()
            if let userId = auth.userID { await viewModel.load(userId: userId) }
        }
        .navigationDestination(isPresented: $showFriendRequests) {
            if let friendshipService {
                FriendRequestsView(viewModel: FriendRequestsViewModel(service: friendshipService),
                                   service: friendshipService)
            }
        }
        .onChange(of: showFriendRequests) { _, isOpen in
            // Accepting someone changes the requests, the leaderboard and the feed.
            guard !isOpen else { return }
            Task {
                await loadRequests()
                if let userId = auth.userID { await viewModel.load(userId: userId) }
            }
        }
        .navigationDestination(item: $profileUserId) { UserProfileDestination(userId: $0) }
        .sheet(isPresented: $showAddFriend, onDismiss: {
            // A new friend changes the leaderboard and the feed.
            if let userId = auth.userID { Task { await viewModel.load(userId: userId) } }
        }) {
            AddFriendView(viewModel: AddFriendViewModel())
        }
        .sheet(isPresented: $showComposer) {
            NewPostView(postService: viewModel.postService) { viewModel.didPost($0) }
        }
        .sheet(item: $commentsPost) { post in
            CommentsView(post: post, postService: viewModel.postService, currentUserId: auth.userID) { delta in
                viewModel.changeCommentCount(postId: post.id, by: delta)
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    // MARK: Friend requests

    private func loadRequests() async {
        guard let friendshipService else { return }
        do {
            incomingRequests = try await friendshipService.incomingRequests()
        } catch {
            print("Loading friend requests failed: \(error)")
        }
    }

    /// "Ada and 2 others want to be friends", shown while requests are waiting.
    private var friendRequestBanner: some View {
        Button {
            showFriendRequests = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    ForEach(Array(incomingRequests.prefix(3).enumerated().reversed()), id: \.element.id) { index, user in
                        UserAvatar(userId: user.id, size: 34) {
                            SmallAvatar(initials: user.initials, size: 34)
                        }
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .offset(x: CGFloat(index) * 16)
                    }
                }
                .frame(width: 34 + CGFloat(min(incomingRequests.count, 3) - 1) * 16, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(requestTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                        .lineLimit(2)
                    Text("Tap to accept or decline")
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(HomeColor.inactive)
            }
            .padding(12)
            .background(HomeColor.yellow.opacity(0.35), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.yellow))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens your friend requests")
    }

    private var requestTitle: String {
        guard let first = incomingRequests.first else { return "" }
        let others = incomingRequests.count - 1
        switch others {
        case 0: return "\(first.displayName) wants to be friends"
        case 1: return "\(first.displayName) and 1 other want to be friends"
        default: return "\(first.displayName) and \(others) others want to be friends"
        }
    }

    // MARK: Leaderboard

    private var leaderboardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Leaderboard")
                Spacer()
                NavigationLink("See all") { LeaderboardView() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HomeColor.purple)
            }
            Text("You and your friends · XP this week")
                .font(.caption)
                .foregroundStyle(HomeColor.inactive)

            Group {
                if viewModel.leaderboardFailed {
                    Text("Couldn't load the leaderboard.")
                        .font(.subheadline)
                        .foregroundStyle(HomeColor.inactive)
                        .padding(12)
                } else if viewModel.leaderboard == nil {
                    ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity).padding(12)
                } else {
                    VStack(spacing: 4) {
                        ForEach(Array(viewModel.leaderboardRows.enumerated()), id: \.element.id) { index, entry in
                            if entry.userId == auth.userID {
                                leaderboardRow(entry, colorIndex: index)
                            } else {
                                NavigationLink {
                                    UserProfileDestination(userId: entry.userId)
                                } label: {
                                    leaderboardRow(entry, colorIndex: index)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Opens \(entry.username)'s profile")
                            }
                        }
                        if viewModel.leaderboard?.entries.count ?? 0 <= 1 {
                            Button {
                                showAddFriend = true
                            } label: {
                                Label("Add friends to see how you stack up.", systemImage: "person.badge.plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(HomeColor.purple)
                            }
                            .padding(.vertical, 8)
                        }
                    }
                    .padding(8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(HomeColor.lavender))
        }
    }

    private func leaderboardRow(_ entry: LeaderboardEntry, colorIndex: Int) -> some View {
        let isMe = entry.userId == auth.userID
        let avatarColors = [HomeColor.yellow, HomeColor.lavender, Color(hex: 0xE4EAD3)]
        return HStack(spacing: 12) {
            Text("\(entry.rank)")
                .font(.system(size: 17, weight: .bold))
                .frame(width: 20)
            UserAvatar(userId: entry.userId, size: 36) {
                InitialsAvatar(name: entry.username, size: 36,
                               fill: isMe ? Color(hex: 0xFFF7E0) : avatarColors[colorIndex % avatarColors.count])
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "\(entry.username) (You)" : entry.username)
                    .font(.system(size: 15, weight: .semibold))
                Text("\(entry.xp.formatted()) XP this week")
                    .font(.caption)
                    .opacity(0.85)
            }
            Spacer(minLength: 0)
            if !isMe {
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(HomeColor.inactive)
            }
        }
        .foregroundStyle(isMe ? .white : HomeColor.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isMe ? HomeColor.olive : .clear, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    // MARK: Friend activity

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Friend activity")
                Spacer()
                Button {
                    showComposer = true
                } label: {
                    Label("Post", systemImage: "square.and.pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HomeColor.purple)
                }
            }

            ThemedSegmentedPicker(
                options: FeedScope.allCases,
                selection: Binding(
                    get: { viewModel.feedScope },
                    set: { scope in Task { await viewModel.setFeedScope(scope) } }
                )
            ) { scope in
                Label(scope.title, systemImage: scope == .everyone ? "globe" : "person.2")
            }

            switch viewModel.feedState {
            case .loading:
                ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity).padding(.vertical, 24)
            case .failed:
                VStack(spacing: 8) {
                    Text("Couldn't load activity.")
                        .font(.subheadline)
                        .foregroundStyle(HomeColor.inactive)
                    Button("Try again") { Task { await viewModel.loadFeed() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HomeColor.purple)
                }
                .frame(maxWidth: .infinity)
                .drillCard()
            case .loaded where viewModel.feed.isEmpty:
                HStack(spacing: 14) {
                    Tuxley(mood: .thinking)
                        .frame(width: 52, height: 60)
                    Text(viewModel.feedScope == .friends
                         ? "No activity yet. Share an update, or add friends to see what they're practicing."
                         : "No posts yet. Share an update to get things started.")
                        .font(.subheadline)
                        .foregroundStyle(HomeColor.inactive)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .drillCard()
            case .loaded:
                ForEach(viewModel.feed) { post in
                    PostCard(
                        post: post,
                        isMine: post.userId == auth.userID,
                        isCheered: auth.userID.map { post.cheers.contains($0) } ?? false,
                        onCheer: {
                            guard let userId = auth.userID else { return }
                            Task { await viewModel.toggleCheer(post, userId: userId) }
                        },
                        onComment: { commentsPost = post },
                        onDelete: { Task { await viewModel.delete(post) } },
                        onAuthorTap: post.userId == auth.userID ? nil : { profileUserId = post.userId }
                    )
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(HomeColor.text)
    }
}

#Preview {
    NavigationStack {
        CommunityView(postService: MockPostService())
    }
    .environment(AuthManager())
    .environment(\.friendshipService, MockFriendshipService())
}
