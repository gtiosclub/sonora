//
//  SettingsView.swift
//  Sonora
//
//  Created by Jocelyn Chen on 11/14/26.
//

import SwiftUI

enum SettingsRoute: Hashable, Identifiable {
    case editProfile, changePassword, email
    case privacyData, connectedApps
    case appNotifications

    var id: Self { self }

    var title: String {
        switch self {
        case .editProfile: "Edit Profile"
        case .changePassword: "Change Password"
        case .email: "Email"
        case .privacyData: "Privacy & Data"
        case .connectedApps: "Connected Apps"
        case .appNotifications: "App Notifications"
        }
    }
}

struct SettingsView: View {
    let initials: String
    let makeEditViewModel: () -> EditProfileViewModel

    @Environment(AuthManager.self) private var auth
    @State private var route: SettingsRoute?
    @State private var showSignOutConfirmation = false

    private let sections: [(title: String, rows: [SettingsRoute])] = [
        ("Account", [.editProfile, .changePassword, .email]),
        ("Preferences", [.privacyData, .connectedApps]),
        ("Notifications", [.appNotifications])
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                SonoraTopBar(title: "Settings") {
                    BackButton()
                } trailing: {
                    SmallAvatar(initials: String(initials.prefix(1)), size: 40)
                }

                ForEach(sections, id: \.title) { section in
                    VStack(spacing: 0) {
                        Text(section.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(ProfilePalette.deepPlum)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .glassCard(cornerRadius: 14, tint: ProfilePalette.sectionFill)
                            .padding(.bottom, 4)

                        ForEach(Array(section.rows.enumerated()), id: \.element) { index, row in
                            Button { route = row } label: {
                                HStack {
                                    Text(row.title).font(.footnote.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote)
                                }
                                .foregroundStyle(ProfilePalette.secondaryText)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < section.rows.count - 1 {
                                Divider().padding(.horizontal, 16)
                            }
                        }
                    }
                }
                Button { showSignOutConfirmation = true } label: {
                    HStack {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                        Text("Log Out")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.red.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .fontDesign(.rounded)
        .background(ProfilePalette.softBeige.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .alert("Log Out", isPresented: $showSignOutConfirmation) {
            Button("Log Out", role: .destructive) { try? auth.signOut() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Are you sure you want to log out?")
        }
        .navigationDestination(item: $route) { route in
            switch route {
            case .editProfile:
                EditProfileView(viewModel: makeEditViewModel())
            case .changePassword:
                ChangePasswordView()
            case .connectedApps:
                ConnectedAppsView()
            default:
                ComingSoonView(title: route.title)
            }
        }
    }
}

