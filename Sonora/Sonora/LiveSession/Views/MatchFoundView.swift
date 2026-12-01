//
//  MatchFoundView.swift
//  Sonora
//
//  Created by Nabiha Khalid on 16/10/26.
//

import FirebaseFirestore
import SwiftUI

struct MatchFoundView: View {
    @Environment(AuthManager.self) private var auth
    @State private var sessionListener: ListenerRegistration?
    @State private var hasAccepted = false
    @State private var isSubmitting = false
    @State private var actionError: String?
    
    let session: Session
    let onSessionUpdate: (Session) -> Void
    
    @State private var opponentName: String?
    @State private var opponentSkills: SkillProfile?
    @State private var showOpponentProfile = false
    @State private var isLoadingOpponent = true
    @State private var opponentError: String?

    /// The other participant. Uses the signed-in user's id, which is there at once,
    /// not `currentUser`, whose Firestore doc can still be loading.
    private var opponentID: String? {
        guard let currentUserID = auth.userID else { return nil }
        return session.participants.first { $0 != currentUserID }
    }
    
    
    var body: some View {
        AppLayout(backgroundColor: HomeColor.background) {
            VStack(spacing: 0) {

                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        // Match header
                        matchHeader

                        // Opponent card
                        opponentCard

                        // Session rules
                        sessionRules

                        if hasAccepted {
                            acceptedStatus
                        }

                        if let actionError {
                            Text(actionError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Fixed actions, outside ScrollView
                VStack(spacing: 8) {
                    Text(
                        hasAccepted
                        ? "You accepted this session."
                        : "Ready? Accept to start practicing."
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(HomeColor.text.opacity(0.6))

                    PrimaryButton(
                        title: isSubmitting
                            ? "Please wait..."
                            : (hasAccepted ? "Accepted" : "Start session"),
                        action: acceptInvitation,
                        backgroundColor: HomeColor.purple
                    )
                    .disabled(isSubmitting || hasAccepted)

                    Button(action: declineInvitation) {
                        Text("Decline invitation")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HomeColor.purple)
                            .padding(.vertical, 6)
                    }
                    .disabled(isSubmitting)
                }
                .padding(.top, 12)
                .background(HomeColor.background)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationBarBackButtonHidden(true)
        .onAppear {
            hasAccepted = session.acceptedBy.contains(auth.userID ?? "")
            startListening()
            Task { await AgoraManager.prepare() }
        }
        .onDisappear {
            sessionListener?.remove()
            sessionListener = nil
        }
        .task(id: opponentID) {
            if session.opponentType == .human {
                await loadOpponent()
            }
        }
        .sheet(isPresented: $showOpponentProfile) {
            opponentProfileSheet
        }
    }
    
    private var matchHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .foregroundStyle(HomeColor.olive)

                Text("MATCH FOUND")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(HomeColor.olive)

                Image(systemName: "sparkles")
                    .foregroundStyle(HomeColor.olive)
            }

            Text("It's a Match!")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(HomeColor.purple)

        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }
    
    
    private var opponentCard: some View {
        VStack(spacing: 16) {

            // Avatar
            UserAvatar(userId: opponentID, size: 88) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 76))
                    .foregroundStyle(HomeColor.purple)
                    .padding(8)
                    .background(
                        HomeColor.lavender.opacity(0.3),
                        in: Circle()
                    )
            }
            // Name
            VStack(spacing: 5) {
                Text(
                    session.opponentType == .ai
                    ? "AI Practice Partner"
                    : opponentName ?? (
                        isLoadingOpponent
                        ? "Finding your partner..."
                        : "Your practice partner"
                    )
                )
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(HomeColor.text)
                .multilineTextAlignment(.center)

                Text(
                    session.opponentType == .ai
                    ? "Always ready to help you improve"
                    : "Your conversation partner"
                )
                .font(.system(size: 13))
                .foregroundStyle(HomeColor.text.opacity(0.6))
            }

            // View profile
            if session.opponentType == .human {
                Button {
                    showOpponentProfile = true
                } label: {
                    HStack(spacing: 6) {
                        Text("View profile")
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(HomeColor.purple)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(
                        HomeColor.lavender.opacity(0.35),
                        in: Capsule()
                    )
                }
                .disabled(opponentID == nil || isLoadingOpponent)
            }

            // Shared practice prompt
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 23))
                    .foregroundStyle(HomeColor.purple)

                Text(
                    session.prompt
                    ?? "You're both practicing clear, confident interview answers."
                )
                .font(.system(size: 14))
                .foregroundStyle(HomeColor.text)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                HomeColor.lavender.opacity(0.4),
                in: RoundedRectangle(cornerRadius: 14)
            )

            // Session details
            HStack(spacing: 8) {
                matchTag("10 mins")
                matchTag(session.mode.displayName)
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)

            Text("Both participants need to accept before the session starts.")
                .font(.system(size: 12))
                .foregroundStyle(HomeColor.text.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(HomeColor.lavender, lineWidth: 1.5)
        )
        .shadow(
            color: HomeColor.purple.opacity(0.06),
            radius: 10,
            y: 4
        )
    }
    
    private var sessionRules: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(HomeColor.olive)

                Text("Session Rules")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(HomeColor.text)
            }

            VStack(alignment: .leading, spacing: 15) {
                ruleRow(
                    "Take turns. Listen and Observe when the other person is speaking."
                )

                ruleRow(
                    "Be specific. Share one useful note after each turn."
                )

                ruleRow(
                    "Keep it kind. This is a judgment-free practice space."
                )
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HomeColor.olive.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 20)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(HomeColor.olive.opacity(0.2), lineWidth: 1)
        )
    }
    
    private var acceptedStatus: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(HomeColor.olive)

            VStack(alignment: .leading, spacing: 3) {
                Text("You're all set!")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HomeColor.text)

                Text("Waiting for your partner to accept...")
                    .font(.system(size: 13))
                    .foregroundStyle(HomeColor.text.opacity(0.65))
            }

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            HomeColor.olive.opacity(0.15),
            in: RoundedRectangle(cornerRadius: 15)
        )
    }
    
    private var opponentProfileSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {

                    // Profile header
                    VStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 82))
                            .foregroundStyle(HomeColor.purple)
                            .padding(10)
                            .background(
                                HomeColor.lavender.opacity(0.3),
                                in: Circle()
                            )

                        Text(opponentName ?? "Your practice partner")
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(HomeColor.text)
                            .multilineTextAlignment(.center)

                        Text("YOUR PRACTICE PARTNER")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(HomeColor.olive)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)

                    // Skills
                    VStack(spacing: 16) {
                        VStack(spacing: 5) {
                            Text("Speaking Skills")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(HomeColor.purple)

                            Text("A snapshot of their communication skills")
                                .font(.system(size: 13))
                                .foregroundStyle(HomeColor.text.opacity(0.6))
                                .multilineTextAlignment(.center)
                        }

                        if isLoadingOpponent {
                            ProgressView("Loading speaking skills...")
                                .padding(30)
                        } else if let opponentError {
                            Text(opponentError)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(20)
                        } else if let skills = opponentSkills {
                            VStack(spacing: 12) {
                                skillCard(title: "Content", skill: skills.content)
                                skillCard(title: "Clarity", skill: skills.clarity)
                                skillCard(title: "Confidence", skill: skills.confidence)
                                skillCard(title: "Engaging", skill: skills.engaging)
                            }
                        } else {
                            Text("No speaking skill data available yet.")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .padding(20)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background(
                        Color.white,
                        in: RoundedRectangle(cornerRadius: 22)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22)
                            .stroke(HomeColor.lavender, lineWidth: 1.5)
                    )

                    // Full profile button
                    if let opponentID {
                        NavigationLink {
                            UserProfileDestination(userId: opponentID)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "person.text.rectangle")

                                Text("View full profile")

                                Spacer()

                                Image(systemName: "arrow.up.right")
                            }
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(
                                HomeColor.purple,
                                in: RoundedRectangle(cornerRadius: 15)
                            )
                        }
                    }
                }
                .padding(20)
                .padding(.bottom, 25)
            }
            .background(HomeColor.background.ignoresSafeArea())
            .navigationTitle("Partner Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        showOpponentProfile = false
                    }
                    .foregroundStyle(HomeColor.purple)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
    
    // Reusable tags from the original match screen.
    private func matchTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(HomeColor.text)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(
                HomeColor.olive.opacity(0.22),
                in: Capsule()
            )
    }

    private func ruleRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20))
                .foregroundStyle(HomeColor.olive)
                .frame(width: 25)

            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(HomeColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    private func startListening() {
        guard sessionListener == nil else { return }
        
        sessionListener = listenToSession(sessionId: session.id) { result in
            Task { @MainActor in
                switch result {
                case .success(let updatedSession):
                    hasAccepted = updatedSession.acceptedBy.contains(auth.userID ?? "")
                    if updatedSession.status != .pending {
                        onSessionUpdate(updatedSession)
                    }
                case .failure(let error):
                    actionError = "Couldn't follow this session: \(error.localizedDescription)"
                }
            }
        }
    }
    
    private func acceptInvitation() {
        guard let userId = auth.userID else {
            actionError = "Sign in again to accept this session."
            return
        }
        
        isSubmitting = true
        actionError = nil
        Task {
            do {
                try await acceptSession(userId: userId, sessionID: session.id)
                hasAccepted = true
            } catch {
                actionError = error.localizedDescription
            }
            isSubmitting = false
        }
    }
    
    private func declineInvitation() {
        guard let userId = auth.userID else {
            actionError = "Sign in again to decline this session."
            return
        }
        
        isSubmitting = true
        actionError = nil
        Task {
            do {
                try await declineSession(userId: userId, sessionID: session.id)
                isSubmitting = false
            } catch {
                actionError = error.localizedDescription
                isSubmitting = false
            }
        }
    }
    
    

    private func skillCard(title: String, skill: Skill) -> some View {
        VStack(spacing: 9) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HomeColor.text)

            Text("\(skill.score)/100")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(HomeColor.purple)

            ProgressView(
                value: Double(skill.score),
                total: 100
            )
            .tint(HomeColor.olive)
            .frame(maxWidth: 180)

            Text(
                skill.summary.isEmpty
                    ? "No feedback available yet."
                    : skill.summary
            )
            .font(.system(size: 12))
            .foregroundStyle(HomeColor.text.opacity(0.65))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(15)
        .background(
            HomeColor.lavender.opacity(0.22),
            in: RoundedRectangle(cornerRadius: 15)
        )
    }
    
    private func loadOpponent() async {
        guard let opponentID = opponentID else {
            // Not known yet; .task(id:) runs this again once it is.
            return
        }

        isLoadingOpponent = true
        opponentError = nil
        opponentName = nil
        opponentSkills = nil

        defer {
            isLoadingOpponent = false
        }

        do {
            // Read just the name fields rather than decoding a whole `User`, which
            // fails on any account missing a field (older accounts often are).
            let snapshot = try await Firestore.firestore()
                .collection("Users").document(opponentID).getDocument()
            guard let data = snapshot.data() else {
                opponentError = "Opponent profile could not be found."
                return
            }
            let fullName = (data["fullName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let username = data["username"] as? String ?? ""
            opponentName = fullName.isEmpty ? (username.isEmpty ? "Opponent" : username) : fullName
        } catch {
            opponentError = "Unable to load opponent information. Please try again."
            print("Failed to fetch opponent information: \(error)")
            return
        }

        // Skills are extra: if they can't be read, the profile still shows.
        do {
            opponentSkills = try await SkillProfileService.fetch(for: opponentID)
        } catch {
            print("Failed to fetch opponent skills: \(error)")
        }

    }
    
}

private extension Session.Mode {
    var displayName: String {
        switch self {
        case .interview: "Interview practice"
        case .debate: "Debate"
        case .speech: "Public speaking"
        }
    }
}
    #Preview {
        MatchFoundView(
            session: Session(
                id: "preview",
                participants: ["user", "partner"],
                status: .pending,
                acceptedBy: [],
                mode: .interview,
                opponentType: .human,
                startTime: nil,
                createdAt: .now
            ),
            onSessionUpdate: { _ in }
        )
    }




//#Preview {
//    MatchFoundView()
//}

