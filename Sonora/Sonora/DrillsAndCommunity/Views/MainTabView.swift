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
    /// Measured height of the floating tab bar.
    @State private var tabBarHeight: CGFloat = 0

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
        // The glass tab bar floats over the content so screens scroll beneath it.
        // Each tab's NavigationStack gets matching bottom room (see tabStack), so
        // every screen, including pushed ones, still ends above the bar.
        tabContent
        .overlay(alignment: .bottom) {
            if !keyboardShown {
                tabBar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        tabBarHeight = $0
                    }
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
                tabStack { HomeView(onOpenProfile: { tab = .profile }) }
            case .practice:
                tabStack { PracticeView(showBackButton: false) }
            case .community:
                tabStack { CommunityView(postService: postService) }
            case .profile:
                tabStack {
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

    /// A tab's NavigationStack, with bottom room for the floating tab bar.
    /// SwiftUI's safeAreaInset doesn't reach screens pushed inside a
    /// NavigationStack, so the room is added to the stack's UIKit navigation
    /// controller instead, which passes it to every screen it shows.
    private func tabStack<Root: View>(@ViewBuilder _ root: () -> Root) -> some View {
        NavigationStack {
            root().background(NavigationBottomInset(inset: keyboardShown ? 0 : tabBarHeight + 8))
        }
    }

    private var initialProfile: UserProfile {
        guard let user = auth.currentUser else { return exampleUserProfile }
        return UserProfile(
            id: user.userId, fullName: "", username: user.username,
            email: user.email, phoneNumber: "", bio: "",
            totalSessions: 0, totalSpeakingSeconds: 0,
            modes: [])
    }

    /// Liquid Glass pill bar: the selected tab is olive (filled icon), the rest purple.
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
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 14)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 32))
        .padding(.horizontal, 14)
    }
}

/// Adds bottom safe area to the UIKit navigation controller behind the
/// NavigationStack it sits in, so every screen in that stack keeps clear of
/// the floating tab bar.
private struct NavigationBottomInset: UIViewControllerRepresentable {
    let inset: CGFloat

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.inset = inset
    }

    final class Controller: UIViewController {
        var inset: CGFloat = 0 { didSet { apply() } }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            apply()
        }

        private func apply() {
            let nav = navigationController ?? sequence(first: view as UIResponder, next: \.next)
                .lazy.compactMap { $0 as? UINavigationController }.first
            guard let nav, nav.additionalSafeAreaInsets.bottom != inset else { return }
            nav.additionalSafeAreaInsets.bottom = inset
        }
    }
}

#Preview {
    NavigationStack {
        MainTabView()
    }
    .environment(AuthManager())
}
