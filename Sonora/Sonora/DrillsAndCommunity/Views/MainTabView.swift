//
//  MainTabView.swift
//  Sonora
//
//  Created by Sruthi Vangavolu on 11/12/26.
//

import SwiftUI

/// Signed-in root: the 4 tabs from the home page Figma
struct MainTabView: View {
    @Environment(AuthManager.self) private var auth
    @State private var tab = Tab.home
    // Real friends from Firestore (FriendshipService+Servicing.swift).
    // MockFriendshipService is still there for previews.
    @State private var friendshipService: any FriendshipServicing = FriendshipService()
    @State private var postService: any PostServicing = PostService()
    /// The tab bar steps aside while typing, instead of riding up on the keyboard.
    @State private var keyboardShown = false

    enum Tab: String, CaseIterable {
        case home = "Home", practice = "Practice", community = "Community", profile = "Profile"

        /// Home and Profile use SF Symbols. Practice and Community use custom
        /// vector icons in Assets.xcassets (TabPractice, TabCommunity, TabCommunityFill)
        /// to match the design; SF Symbols has no equivalents.
        @ViewBuilder
        func iconImage(selected: Bool) -> some View {
            switch self {
            case .home:
                Image(systemName: selected ? "house.fill" : "house")
                    .font(.system(size: 24, weight: selected ? .semibold : .regular))
            case .practice:
                Image("TabPractice")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 26, height: 26)
            case .community:
                Image(selected ? "TabCommunityFill" : "TabCommunity")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 26, height: 26)
            case .profile:
                Image(systemName: selected ? "person.fill" : "person")
                    .font(.system(size: 24, weight: selected ? .semibold : .regular))
            }
        }
    }

    var body: some View {
        // The tab bar sits *below* the content instead of floating over it, so
        // every screen (including ones pushed inside a tab's NavigationStack)
        // ends above the bar and its bottom stays reachable. Safe-area insets
        // applied out here aren't passed into the NavigationStacks.
        VStack(spacing: 0) {
            tabContent
            if !keyboardShown {
                tabBar
                    .padding(.top, 8)
            }
        }
        .background(HomeColor.background.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
    }

    private var tabContent: some View {
        Group {
            switch tab {
            case .home:
                NavigationStack { HomeView(onOpenProfile: { tab = .profile }) }
            case .practice:
                NavigationStack { QuickStartView() }
            case .community:
                NavigationStack { CommunityView(postService: postService) }
            case .profile:
                NavigationStack {
                    ProfileView(viewModel: ProfileViewModel(
                                    profile: initialProfile,
                                    streak: auth.currentUser?.streak ?? 0,
                                    repository: FirestoreProfileRepository()),
                                friendshipService: friendshipService,
                                postService: postService)
                }
                // Rebuilt once the signed-in user loads, so the profile (and its photo)
                // never sticks to the placeholder it started with.
                .id(auth.currentUser?.userId ?? "loading")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Lets any screen (e.g. someone's profile) show posts.
        .environment(\.postService, postService)
        .environment(\.friendshipService, friendshipService)
    }

    private var initialProfile: UserProfile {
        guard let user = auth.currentUser else { return exampleUserProfile }
        return UserProfile(
            id: user.userId, fullName: "", username: user.username,
            email: user.email, phoneNumber: "", bio: "",
            totalSessions: 0, totalSpeakingSeconds: 0,
            modes: [])
    }

    /// White pill bar: the selected tab is olive (filled icon), the rest purple.
    private var tabBar: some View {
        HStack {
            ForEach(Tab.allCases, id: \.self) { item in
                let isSelected = tab == item
                Button { tab = item } label: {
                    VStack(spacing: 6) {
                        item.iconImage(selected: isSelected)
                            .frame(height: 30)
                        Text(item.rawValue)
                            .font(.system(size: 14))
                    }
                    .foregroundStyle(isSelected ? HomeColor.olive : HomeColor.purple)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 14)
        .background(.white, in: RoundedRectangle(cornerRadius: 32))
        .overlay(RoundedRectangle(cornerRadius: 32).stroke(HomeColor.border.opacity(0.5)))
        .padding(.horizontal, 14)
    }
}

#Preview {
    NavigationStack {
        MainTabView()
    }
    .environment(AuthManager())
}
