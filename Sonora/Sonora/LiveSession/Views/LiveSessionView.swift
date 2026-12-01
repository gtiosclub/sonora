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
    
    @ObservedObject private var agoraManager = AgoraManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var hasStarted = false
    @State private var isEnding = false
    @State private var sessionListener: ListenerRegistration?   // import FirebaseFirestore
    @State private var showFeedback = false
    @State private var showAnalysis = false
    
    private var channelName: String {
        "sonora-\(session.id)"
    }


    var body: some View {
        AppLayout {
            if isEnding {
                VStack {
                    Spacer()
                    ProgressView("Saving session...")
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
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
                        Task  { await wrapUp(markComplete: true) }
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
        }
        .navigationTitle("Session")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFeedback, onDismiss: { showAnalysis = true }) {
            OpponentFeedbackSheet(
                sessionId: session.id,
                raterId: currentUserId,
                opponentName: opponentName,
                onFinish: { showFeedback = false }
            )
            .interactiveDismissDisabled()
        }
        // After the session (and opponent rating, for human partners), review the analysis.
        // The analysis run saves scores onto the session, so Home/Progress/Drills update.
        .fullScreenCover(isPresented: $showAnalysis) {
            NavigationStack {
                LiveSessionAnalysisView(session: session, userID: currentUserId) {
                    showAnalysis = false
                    dismiss()
                }
            }
        }
        .task {
            if session.opponentType == .human, let id = opponentID {
                opponent = try? await UserService.fetch(userID: id)
            }
        }
        .task {
            guard !hasStarted else { return }
            hasStarted = true
            guard await AgoraManager.requestPermissions() else { dismiss(); return }

            agoraManager.joinChannel(
                channelName: channelName,
                record: session.participants.first == auth.userID
            )
            if sessionListener == nil {
                sessionListener = listenToSession(sessionId: session.id) { result in
                    if case .success(let updated) = result, updated.status == .completed {
                        Task { await wrapUp(markComplete: false) }
                    }
                }
            }
        }
        .onDisappear {
            agoraManager.leaveChannel()
            sessionListener?.remove()
            sessionListener = nil
        }
       
        .navigationBarBackButtonHidden(true)
    }
    
    private func wrapUp(markComplete: Bool) async {
        guard !isEnding else { return }
        isEnding = true
        let sessionID = session.id

        let files = await agoraManager.stopRecording()     // stop before leaving
        agoraManager.leaveChannel()
        if markComplete { try? await completeSession(sessionID: sessionID) }

        // merge + upload + analysis runs in the background; the user doesn't wait for it
        let mode = session.mode
        Task.detached { await RecordingFinisher.finish(files: files, sessionID: sessionID,
                                                       myID: auth.userID,
                                                       opponentID: opponentID,
                                                       mode: mode) }
        presentFeedback()
    }

    private func presentFeedback() {
        if session.opponentType == .human {
            showFeedback = true          // rate the opponent, then analysis (sheet's onDismiss)
        } else {
            showAnalysis = true          // no human opponent to rate; go straight to analysis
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
