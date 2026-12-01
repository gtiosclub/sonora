//
//  ProfileView.swift
//  Sonora
//
//  Created by Jocelyn Chen on 10/12/26.
//

import SwiftUI

struct ProfileView: View {
    @StateObject private var viewModel: ProfileViewModel
    private let friendshipService: FriendshipServicing
    /// For sharing earned badges to the Community feed. nil = badges can't be shared here.
    private let postService: (any PostServicing)?

    @State private var showSettings = false
    @State private var showNotifications = false
    @State private var showFriends = false
    @State private var pendingRequests = 0
    @State private var profilePhoto: UIImage?
    @State private var sharingBadge: AchievementDefinition?
    @State private var showDrillHistory = false
    @State private var showSessionHistory = false
    /// Which topic list the "Add topic" prompt adds to (nil = prompt closed).
    @State private var addingTopicTo: ProfileViewModel.TopicList?
    @State private var newTopic = ""

    init(viewModel: ProfileViewModel, friendshipService: FriendshipServicing,
         postService: (any PostServicing)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.friendshipService = friendshipService
        self.postService = postService
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                SonoraTopBar(title: "Profile") {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.title2)
                            .foregroundStyle(ProfilePalette.deepPlum)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Settings")
                } trailing: {
                    HStack(spacing: 8) {
                        IconSquareButton(systemImage: "bell", label: "Friend requests",
                                         badge: pendingRequests) { showNotifications = true }
                        IconSquareButton(systemImage: "pencil", label: "Edit profile") {
                            viewModel.editProfileTapped()
                        }
                    }
                }

                ProfileBody(
                    data: displayData,
                    photo: profilePhoto,
                    onFriendsTapped: { showFriends = true },
                    onAddMastered: { startAddingTopic(to: .mastered) },
                    onAddChallenging: { startAddingTopic(to: .challenging) },
                    onRemoveMastered: { topic in
                        Task { await viewModel.removeTopic(topic, from: .mastered) }
                    },
                    onRemoveChallenging: { topic in
                        Task { await viewModel.removeTopic(topic, from: .challenging) }
                    },
                    onDrillsTapped: { showDrillHistory = true },
                    onSessionsTapped: { showSessionHistory = true },
                    onViewProgress: { viewModel.viewProgressTapped() }
                ) { }

                if !viewModel.skillAverages.isEmpty {
                    ProfileSection(title: "Skill Averages:") {
                        VStack(spacing: 10) {
                            ForEach(viewModel.skillAverages, id: \.name) { skill in
                                HStack(spacing: 10) {
                                    Text(skill.name)
                                        .font(.caption.weight(.medium))
                                        .frame(width: 90, alignment: .leading)
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(ProfilePalette.lavender.opacity(0.3))
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(ProfilePalette.calmGreen)
                                                .frame(width: geo.size.width * CGFloat(skill.score) / 100)
                                        }
                                    }
                                    .frame(height: 14)
                                    Text("\(skill.score)")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 30, alignment: .trailing)
                                }
                            }
                            HStack {
                                Spacer()
                                Text("Overall: \(viewModel.overallScore)")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(ProfilePalette.deepPlum)
                            }
                        }
                        .padding(12)
                        .foregroundStyle(ProfilePalette.deepPlum)
                        .background(RoundedRectangle(cornerRadius: 16).fill(ProfilePalette.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(ProfilePalette.lavender, lineWidth: 1))
                    }
                }

                ProfileSection(title: "History:") {
                    VStack(spacing: 0) {
                        historyRow(title: "Past sessions", icon: "clock.arrow.circlepath") {
                            SessionHistoryView()
                        }
                        Divider().padding(.leading, 48)
                        historyRow(title: "Past drills", icon: "target") {
                            DrillHistoryView()
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 16).fill(ProfilePalette.cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(ProfilePalette.lavender, lineWidth: 1))
                }

                ProfileSection(title: "Badges:") {
                    if postService != nil {
                        Text("Tap a badge you've earned to share it.")
                            .font(.caption)
                            .foregroundStyle(ProfilePalette.secondaryText)
                    }
                    ForEach([AchievementDefinition.Category.drills, .sessions, .streak], id: \.self) { category in
                        Text(badgeHeading(category))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ProfilePalette.secondaryText)
                        if category == .streak {
                            Text("Kept while your daily drill streak lasts.")
                                .font(.caption)
                                .foregroundStyle(ProfilePalette.secondaryText)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 12) {
                            ForEach(viewModel.allBadges.filter { $0.category == category }) { badge in
                                let earned = viewModel.isEarned(badge)
                                Button {
                                    sharingBadge = badge
                                } label: {
                                    BadgeView(emoji: badge.emoji,
                                              name: badge.name,
                                              earned: earned)
                                }
                                .buttonStyle(.plain)
                                .disabled(!earned || postService == nil)
                                .accessibilityHint(earned && postService != nil ? "Shares this badge with your friends" : "")
                            }
                        }
                    }
                }

                if let error = viewModel.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .fontDesign(.rounded)
        .foregroundStyle(ProfilePalette.primaryText)
        .background(ProfilePalette.softBeige.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        // existing destinations
        .navigationDestination(isPresented: $viewModel.showEditProfile) {
            EditProfileView(viewModel: viewModel.makeEditViewModel())
        }
        .navigationDestination(isPresented: $viewModel.showProgress) {
            SpeakingProgressView(viewModel: viewModel.makeProgressViewModel(),
                                 initials: viewModel.initials)
        }
        .navigationDestination(isPresented: $showDrillHistory) { DrillHistoryView() }
        .navigationDestination(isPresented: $showSessionHistory) { SessionHistoryView() }
        .alert(
            addingTopicTo == .challenging ? "Add a challenging topic" : "Add a mastered topic",
            isPresented: Binding(
                get: { addingTopicTo != nil },
                set: { if !$0 { addingTopicTo = nil } }
            )
        ) {
            TextField("Topic", text: $newTopic)
            Button("Cancel", role: .cancel) { addingTopicTo = nil }
            Button("Add") {
                if let list = addingTopicTo {
                    let topic = newTopic
                    Task { await viewModel.addTopic(topic, to: list) }
                }
                addingTopicTo = nil
            }
        }
        // new destinations
        .navigationDestination(isPresented: $showSettings) {
            SettingsView(initials: viewModel.initials,
                         makeEditViewModel: { viewModel.makeEditViewModel() })
        }
        .navigationDestination(isPresented: $showNotifications) {
            FriendRequestsView(viewModel: FriendRequestsViewModel(service: friendshipService),
                               service: friendshipService)
        }
        .navigationDestination(isPresented: $showFriends) {
            FriendsListView(viewModel: FriendsListViewModel(service: friendshipService),
                            service: friendshipService)
        }
        .onChange(of: showNotifications) { _, isOpen in if !isOpen { refreshCounts() } }
        // Opt-in sharing: an earned badge opens the composer with the badge attached.
        .sheet(item: $sharingBadge) { badge in
            if let postService {
                NewPostView(
                    postService: postService,
                    title: "Share badge",
                    draft: NewPost(content: "", kind: .badgeEarned,
                                   snapshot: "\(badge.emoji) \(badge.name)", badgeId: badge.id)
                ) { _ in }
            }
        }
        .onChange(of: showFriends) { _, isOpen in if !isOpen { refreshCounts() } }
        .task {
            await viewModel.load()
            await viewModel.loadFriendCount()
            await loadPending()
            profilePhoto = ProfilePhotoStore.load(for: viewModel.profile.id)
                ?? await ProfilePhotoStore.fetchAndCache(for: viewModel.profile.id)
        }
        .refreshable {
            await viewModel.load()
            await viewModel.loadFriendCount()
            await loadPending()
        }
        .onChange(of: viewModel.showEditProfile) { _, showing in
            if !showing {
                profilePhoto = ProfilePhotoStore.load(for: viewModel.profile.id)
            }
        }
    }

    private var displayData: ProfileDisplayData {
        ProfileDisplayData(
            displayName: viewModel.displayName,
            pronouns: "",
            initials: viewModel.initials,
            drills: viewModel.drillsText,
            sessions: viewModel.sessionsText,
            friends: viewModel.friendsText,
            level: viewModel.levelText,
            xpProgress: viewModel.xpProgressText,
            streak: viewModel.streakText,
            bio: viewModel.bio,
            mastered: viewModel.masteredTopics,
            challenging: viewModel.challengingTopics
        )
    }

    private func startAddingTopic(to list: ProfileViewModel.TopicList) {
        newTopic = ""
        addingTopicTo = list
    }

    private func refreshCounts() {
        Task {
            await viewModel.loadFriendCount()
            await loadPending()
        }
    }

    private func historyRow<Destination: View>(
        title: String,
        icon: String,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                    .frame(width: 24)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(ProfilePalette.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadPending() async {
        pendingRequests = (try? await friendshipService.incomingRequests().count) ?? 0
    }
}

#Preview {
    NavigationStack {
        ProfileView(viewModel: ProfileViewModel(profile: exampleUserProfile, streak: 5),
                    friendshipService: MockFriendshipService())
    }
}

private func badgeHeading(_ category: AchievementDefinition.Category) -> String {
    switch category {
    case .drills: "Drill badges"
    case .sessions: "Session badges"
    case .streak: "Streak badges"
    case .weeklyWins: "Weekly wins"
    }
}
