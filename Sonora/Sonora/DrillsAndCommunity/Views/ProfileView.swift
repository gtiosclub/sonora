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

    @State private var showSettings = false
    @State private var showNotifications = false
    @State private var showFriends = false
    @State private var pendingRequests = 0
    @State private var profilePhoto: UIImage?

    init(viewModel: ProfileViewModel, friendshipService: FriendshipServicing) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.friendshipService = friendshipService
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
                    onAddMastered: { viewModel.addMasteredTopicTapped() },
                    onAddChallenging: { viewModel.addChallengingTopicTapped() },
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

                ProfileSection(title: "Badges:") {
                    ForEach([AchievementDefinition.Category.drills, .sessions], id: \.self) { category in
                        Text(category == .drills ? "Drill badges" : "Session badges")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ProfilePalette.secondaryText)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 12) {
                            ForEach(viewModel.allBadges.filter { $0.category == category }) { badge in
                                BadgeView(emoji: badge.emoji,
                                          name: badge.name,
                                          earned: viewModel.isEarned(badge))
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
        .onChange(of: showFriends) { _, isOpen in if !isOpen { refreshCounts() } }
        .task {
            await viewModel.load()
            await viewModel.loadFriendCount()
            await loadPending()
            profilePhoto = ProfilePhotoStore.load(for: viewModel.profile.id)
        }
        .refreshable {
            await viewModel.load()
            await viewModel.loadFriendCount()
            await loadPending()
        }
        .onChange(of: viewModel.showEditProfile) { _, showing in
            if !showing { profilePhoto = ProfilePhotoStore.load(for: viewModel.profile.id) }
        }
    }

    private var displayData: ProfileDisplayData {
        ProfileDisplayData(
            displayName: viewModel.displayName,
            pronouns: viewModel.pronouns,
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

    private func refreshCounts() {
        Task {
            await viewModel.loadFriendCount()
            await loadPending()
        }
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
