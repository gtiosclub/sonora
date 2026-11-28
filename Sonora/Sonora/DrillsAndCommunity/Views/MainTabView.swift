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
    // One shared instance so friend state survives tab switches.
    // Swap for the Firebase FriendshipService once it conforms to FriendshipServicing.
    @State private var friendshipService = MockFriendshipService()

    enum Tab: String, CaseIterable {
        case home = "Home", practice = "Practice", progress = "Progress", profile = "Profile"

        var icon: String {
            switch self {
            case .home: return "house"
            case .practice: return "scope"
            case .progress: return "chart.bar"
            case .profile: return "person"
            }
        }
    }

    var body: some View {
        Group {
            switch tab {
            case .home:
                NavigationStack { HomeView() }
            case .practice:
                ContentView() // existing practice + test links screen
            case .progress:
                NavigationStack { SpeakingProgressView(viewModel: SpeakingProgressViewModel(userId: auth.userID)) }
            case .profile:
                NavigationStack {
                    ProfileView(viewModel: ProfileViewModel(
                                    profile: initialProfile,
                                    streak: auth.currentUser?.streak ?? 0,
                                    repository: FirestoreProfileRepository()),
                                friendshipService: friendshipService)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { tabBar }
    }

    private var initialProfile: UserProfile {
        guard let user = auth.currentUser else { return exampleUserProfile }
        return UserProfile(
            id: user.userId, fullName: "", username: user.username,
            email: user.email, phoneNumber: "", bio: "",
            totalSessions: 0, totalSpeakingSeconds: 0,
            masteredTopics: [], challengingTopics: [], modes: [])
    }

    private var tabBar: some View {
        HStack {
            ForEach(Tab.allCases, id: \.self) { item in
                Button { tab = item } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.body)
                            .frame(height: 20)
                        Text(item.rawValue)
                            .font(.caption2)
                    }
                    .foregroundStyle(tab == item ? HomeColor.olive : HomeColor.inactive)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 6)
        .background(Color(hex: 0xF4F2EC), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(HomeColor.border.opacity(0.6)))
        .padding(.horizontal, 14)
    }
}
