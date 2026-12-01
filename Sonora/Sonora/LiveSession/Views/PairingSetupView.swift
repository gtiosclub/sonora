//
//  PairingSetupView.swift
//  Sonora
//
//  Created by Nabiha Khalid on 16/10/26.
//

import SwiftUI
import Observation

//Screen 1: Pairing Setup
struct PairingSetupView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var practiceType = "Select"
    @State private var topic = ""
    @State private var router = PairingNavigationRouter()
    @State private var selectedDebateTopic: DebateTopic = .aiInEducation
    @State private var practicePartner = "Live person"
    @State private var waitingMode: Session.Mode = .interview
    @State private var isMatching = false

    @State private var matchingError: String?

    let practiceTypes = [
        "Select",
        "Interview Practice",
        "Public Speaking",
        "Debate"
    ]

    let practicePartners = ["Live person", "AI partner"]

    /// `initialPartner`: "Live person" or "AI partner", pre-selected when the screen opens.
    init(initialPartner: String = "Live person") {
        _practicePartner = State(initialValue: initialPartner)
    }

    private var canMatch: Bool { practiceType != "Select" && !isMatching }

    var body: some View {
        NavigationStack(path: $router.path) {
            VStack(alignment: .leading, spacing: 20) {

                Text("Join a Session")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(HomeColor.text)

                // Partner
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("Practice Partner")

                    HStack(spacing: 12) {
                        ForEach(practicePartners, id: \.self) { partner in
                            partnerCard(partner)
                        }
                    }
                }

                // Practice type
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("Practice Type")

                    Menu {
                        Picker("Practice Type", selection: $practiceType) {
                            ForEach(practiceTypes, id: \.self) { type in
                                Text(type).tag(type)
                            }
                        }
                    } label: {
                        fieldLabel(practiceType, isPlaceholder: practiceType == "Select")
                    }
                }

                // Debate topic
                if practiceType == "Debate" {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionLabel("Topic")

                        Menu {
                            Picker("Debate Topic", selection: $selectedDebateTopic) {
                                ForEach(DebateTopic.allCases) { topic in
                                    Text(topic.question).tag(topic)
                                }
                            }
                        } label: {
                            fieldLabel(selectedDebateTopic.question, isPlaceholder: false)
                        }
                    }
                }

                Text("Session Length: 20 mins")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(HomeColor.text)

                Spacer()

                Button {
                    findMatch()
                } label: {
                    HStack(spacing: 8) {
                        if isMatching { ProgressView().tint(.white) }
                        Text("Find a match")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        canMatch ? HomeColor.purple : HomeColor.inactive.opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                }
                .disabled(!canMatch)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(HomeColor.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(HomeColor.purple)
                }
            }
            .navigationDestination(for: PairingRoute.self) { route in
                switch route {
                case .waiting(let matchingStartedAt):
                    WaitingView(
                        mode: waitingMode,
                        topic: waitingMode == .debate ? selectedDebateTopic : nil,
                        matchingStartedAt: matchingStartedAt
                    ) { session in
                        routeFromWaiting(session)
                    }
                case .invitation(let session):
                    MatchFoundView(session: session) { updatedSession in
                        handleInvitationUpdate(updatedSession)
                    }
                case .active(let session):
                    LiveSessionView(session: session)
                }
            }
        }
        .alert("Couldn't find a match", isPresented: Binding(
            get: { matchingError != nil },
            set: { if !$0 { matchingError = nil } }
        )) {
            Button("OK", role: .cancel) { matchingError = nil }
        } message: {
            Text(matchingError ?? "Please try again.")
        }
    }

    // MARK: - Subviews

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(HomeColor.text)
    }

    private func partnerCard(_ partner: String) -> some View {
        let isSelected = practicePartner == partner
        let isLive = partner == "Live person"

        return Button {
            practicePartner = partner
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: isLive ? "person.2.fill" : "sparkles")
                    .font(.title3)
                Text(isLive ? "Live Person" : "AI Partner")
                    .font(.system(size: 13))
            }
            .foregroundStyle(isSelected ? Color.white : HomeColor.text)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 92)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected ? HomeColor.olive : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? HomeColor.olive : HomeColor.lavender, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func fieldLabel(_ text: String, isPlaceholder: Bool) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(isPlaceholder ? HomeColor.inactive : HomeColor.text)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.down")
                .font(.caption.bold())
                .foregroundStyle(HomeColor.text)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(HomeColor.lavender))
    }

    // MARK: - Matching

    private func findMatch() {
        Task { @MainActor in
            isMatching = true
            defer { isMatching = false }
            do {
                let selectedMode: Session.Mode
                switch practiceType {
                case "Interview Practice": selectedMode = .interview
                case "Debate":             selectedMode = .debate
                case "Public Speaking":    selectedMode = .speech
                default:                   selectedMode = .interview
                }

                waitingMode = selectedMode

                if practicePartner == "AI partner" {
                    let session = try await createAISession(
                        userId: auth.currentUser?.id ?? "",
                        mode: selectedMode,
                        topic: selectedMode == .debate ? selectedDebateTopic : nil
                    )
                    routeToSession(session)
                } else {
                    let matchingStartedAt = Date()
                    let session = try await requestRandomMatch(
                        userId: auth.currentUser?.id ?? "",
                        mode: selectedMode,
                        topic: selectedMode == .debate ? selectedDebateTopic : nil
                    )

                    if let session {
                        routeToSession(session)
                    } else {
                        router.path.append(.waiting(matchingStartedAt))
                    }
                }
            } catch {
                print("Matching failed: \(error)")
                matchingError = error.localizedDescription
            }
        }
    }

    private func routeToSession(_ session: Session) {
        switch session.status {
        case .pending:
            router.path.append(.invitation(session))
        case .active:
            router.path.append(.active(session))
        case .declined, .deleted, .completed:
            router.path.removeAll()
            dismiss()
        }
    }

    private func routeFromWaiting(_ session: Session) {
        var path = router.path
        if case .waiting = path.last { path.removeLast() }

        switch session.status {
        case .pending: path.append(.invitation(session))
        case .active:  path.append(.active(session))
        case .declined, .deleted, .completed:
            router.path = []; dismiss(); return
        }
        router.path = path          // one mutation
    }

    private func handleInvitationUpdate(_ session: Session) {
        switch session.status {
        case .pending: break
        case .active:
            if let i = router.path.lastIndex(where: {
                if case .invitation(let s) = $0 { return s.id == session.id }
                return false
            }) {
                router.path[i] = .active(session)
            }
        case .declined, .deleted, .completed:
            router.path.removeAll(); dismiss()
        }
    }
}

private enum PairingRoute: Hashable {
    case waiting(Date)
    case invitation(Session)
    case active(Session)

    static func == (lhs: PairingRoute, rhs: PairingRoute) -> Bool {
        switch (lhs, rhs) {
        case let (.waiting(lhsDate), .waiting(rhsDate)):
            return lhsDate == rhsDate
        case let (.invitation(lhsSession), .invitation(rhsSession)):
            return lhsSession.id == rhsSession.id
        case let (.active(lhsSession), .active(rhsSession)):
            return lhsSession.id == rhsSession.id
        default:
            return false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .waiting(let date):
            hasher.combine(0)
            hasher.combine(date)
        case .invitation(let session):
            hasher.combine(1)
            hasher.combine(session.id)
        case .active(let session):
            hasher.combine(2)
            hasher.combine(session.id)
        }
    }
}

@MainActor
@Observable
private final class PairingNavigationRouter {
    var path: [PairingRoute] = []
}

#Preview {
    PairingSetupView()
        .environment(AuthManager())
}
