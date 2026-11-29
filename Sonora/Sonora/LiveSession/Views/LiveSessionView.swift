import SwiftUI
import UIKit
import FirebaseFirestore

struct LiveSessionView: View {
    let session: Session
    
    @Environment(AuthManager.self) private var auth
    @State private var opponent: User?

    private var currentUserId: String { auth.userID ?? "" }

    private var opponentID: String? {
        session.participants.first { $0 != auth.userID }
    }

    private var opponentName: String {
        session.opponentType == .ai
            ? "AI Practice Partner"
            : (opponent?.username ?? "your partner")
    }
    
    @StateObject private var agoraManager = AgoraManager()
    @Environment(\.dismiss) private var dismiss
    @State private var isEnding = false
    @State private var sessionListener: ListenerRegistration?   // import FirebaseFirestore
    @State private var showFeedback = false
    
    private var channelName: String {
        "sonora-\(session.id)"
    }


    var body: some View {
        AppLayout {
            VStack(alignment: .leading, spacing: 20) {
                Text("Practice session")
                    .font(.title2.bold())

                Text("Your video")
                    .font(.headline)

                AgoraVideoView { view in
                    agoraManager.setupLocalVideo(view: view)
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                Text("\(opponentName)'s video")
                    .font(.headline)

                if let remoteUID = agoraManager.remoteUID {
                    AgoraVideoView { view in
                        agoraManager.setupRemoteVideo(
                            uid: remoteUID,
                            view: view
                        )
                    }
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("Waiting for \(opponentName) to join...")                        .frame(maxWidth: .infinity, minHeight: 220)
                        .background(Color.gray.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Spacer()
                Button(role: .destructive) {
                    Task { await endSession() }
                } label: {
                    Label("End session", systemImage: "phone.down.fill")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.red)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(isEnding)
            }
            .padding()
        }
        .navigationTitle("Session")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFeedback, onDismiss: { dismiss() }) {
            OpponentFeedbackSheet(
                sessionId: session.id,
                raterId: currentUserId,
                opponentName: opponentName,
                onFinish: { showFeedback = false }
            )
            .interactiveDismissDisabled()
        }
        .task {
            if session.opponentType == .human, let id = opponentID {
                opponent = try? await UserService.fetch(userID: id)
            }
        }
        .onAppear {
            agoraManager.joinChannel(
                channelName: channelName,
            )
            sessionListener = listenToSession(sessionId: session.id) { result in
                    if case .success(let updated) = result, updated.status == .completed {
                        agoraManager.leaveChannel()
                        presentFeedback()
                    }
                }
        }
        .onDisappear {
            agoraManager.leaveChannel()
            sessionListener?.remove()
        }
    }
    private func endSession() async {
        guard !isEnding else { return }
        isEnding = true
        agoraManager.leaveChannel()
        do {
            try await completeSession(sessionID: session.id)
        } catch {
            print("completeSession failed:", error)
        }
        presentFeedback()
    }
    
    private func presentFeedback() {
        if session.opponentType == .human {
            showFeedback = true
        } else {
            dismiss()          // no human opponent to rate
        }
    }
}

struct AgoraVideoView: UIViewRepresentable {
    let setup: (UIView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black

        DispatchQueue.main.async {
            setup(view)
        }

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
