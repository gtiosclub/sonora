import SwiftUI
@preconcurrency import AVFoundation

struct DrillRecordingView: View {
    let drill: any DrillKind
    let drillText: String
    let prompt: String
    let mode: Session.Mode
    let session: Session?

    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = DrillCameraRecorder()
    @State private var timeRemaining = 120
    @State private var isRecording = false
    @State private var outcome: DrillCompletionService.Outcome?
    @State private var leveledUp: XPLevel?
    @State private var error: String?
    @State private var permissionDenied = false

    private var timeString: String {
        let m = timeRemaining / 60
        let s = timeRemaining % 60
        return String(format: "%d:%02d", m, s)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let outcome {
                completionView(outcome)
            } else if permissionDenied {
                permissionDeniedView
            } else {
                recordingView
            }
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            let granted = await AgoraManager.requestPermissions()
            guard granted else { permissionDenied = true; return }
            recorder.configure()
            await recorder.startRunning()
            recorder.startRecording()
            isRecording = true
        }
        .task(id: isRecording) {
            guard isRecording else { return }
            while isRecording && timeRemaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard isRecording else { return }
                timeRemaining -= 1
            }
            if isRecording { await finishDrill() }
        }
        .onDisappear {
            recorder.stopRunning()
            if outcome != nil { recorder.cleanup() }
        }
    }

    // MARK: - Recording

    private var recordingView: some View {
        ZStack {
            CameraPreview(session: recorder.session)
                .ignoresSafeArea()

            VStack {
                HStack {
                    BackButton()
                    Spacer()
                    recordingPill
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 16)

                Spacer()

                promptOverlay

                Button {
                    Task { await finishDrill() }
                } label: {
                    Label("I'm done", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(DrillPrimaryButtonStyle())
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
    }

    private var recordingPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.red)
                .frame(width: 10, height: 10)
            Text(timeString)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.5), in: Capsule())
    }

    private var promptOverlay: some View {
        VStack(spacing: 6) {
            Text(drill.title)
                .font(.system(size: 15, weight: .bold))
            Text(prompt.isEmpty ? drillText : prompt)
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    // MARK: - Permission denied

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            DrillTopBar(title: "Recording")
            Spacer()
            Image(systemName: "video.slash")
                .font(.system(size: 48))
                .foregroundStyle(HomeColor.inactive)
            Text("Camera and microphone access are required to record drills.")
                .font(.subheadline)
                .foregroundStyle(HomeColor.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(DrillPrimaryButtonStyle())
            .padding(.horizontal, 20)
            Spacer()
        }
        .background(HomeColor.background.ignoresSafeArea())
    }

    // MARK: - Completion

    private func completionView(_ outcome: DrillCompletionService.Outcome) -> some View {
        VStack(spacing: 24) {
            DrillTopBar(title: "Drill complete")

            Spacer()

            Tuxley(mood: .happy)
                .frame(width: 100, height: 120)

            VStack(spacing: 8) {
                Text("Nice work!")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(HomeColor.purple)

                HStack(spacing: 16) {
                    statBadge("\u{26A1} +\(outcome.xp) XP", HomeColor.lavender)
                    statBadge("\u{1F525} \(outcome.streak.streak) day streak", HomeColor.yellow)
                }

                if let leveledUp {
                    Text("Level up! Tier \(leveledUp.tier) \u{00B7} Level \(leveledUp.level)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(HomeColor.olive)
                }

                if outcome.streak.usedFreeze {
                    Text("A streak freeze saved your streak!")
                        .font(.caption)
                        .foregroundStyle(HomeColor.orange)
                }
            }

            Spacer()

            Button { dismiss() } label: {
                Text("Done")
            }
            .buttonStyle(DrillPrimaryButtonStyle())

            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(HomeColor.background.ignoresSafeArea())
    }

    private func statBadge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(HomeColor.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(color, in: Capsule())
    }

    // MARK: - Finish

    private func finishDrill() async {
        guard isRecording else { return }
        isRecording = false
        let duration = Double(120 - timeRemaining)
        _ = await recorder.stopRecording()
        guard let userId = auth.userID else { return }

        do {
            let result = try await DrillCompletionService.complete(
                userId: userId,
                mode: mode,
                kind: drill,
                prompt: prompt,
                coachNote: drillText,
                sourceSession: session,
                duration: duration
            )
            outcome = result

            await auth.refreshCurrentUser()

            if let totalXP = try? await XPService.fetchXP(for: userId) {
                let oldLevel = XPService.level(for: totalXP - result.xp)
                let newLevel = XPService.level(for: totalXP)
                if newLevel.tier > oldLevel.tier || newLevel.level > oldLevel.level {
                    leveledUp = newLevel
                }
            }
        } catch {
            self.error = "Failed to save drill: \(error.localizedDescription)"
            isRecording = true
        }
    }
}

// MARK: - Camera recorder

final class DrillCameraRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    nonisolated(unsafe) private var continuation: CheckedContinuation<URL?, Never>?
    private(set) var recordedURL: URL?

    func configure() {
        session.beginConfiguration()
        session.sessionPreset = .medium

        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
           let input = try? AVCaptureDeviceInput(device: camera),
           session.canAddInput(input) {
            session.addInput(input)
        }

        if let mic = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(input) {
            session.addInput(input)
        }

        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }

        session.commitConfiguration()
    }

    func startRunning() async {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { [session] in
                session.startRunning()
                cont.resume()
            }
        }
    }

    func startRecording() {
        guard session.isRunning else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("drill-\(UUID().uuidString).mp4")
        recordedURL = url
        movieOutput.startRecording(to: url, recordingDelegate: self)
    }

    func stopRecording() async -> URL? {
        guard movieOutput.isRecording else { return recordedURL }
        let url = await withCheckedContinuation { cont in
            self.continuation = cont
            movieOutput.stopRecording()
        }
        return url ?? recordedURL
    }

    func stopRunning() {
        Task.detached { [session] in session.stopRunning() }
    }

    func cleanup() {
        if let url = recordedURL { try? FileManager.default.removeItem(at: url) }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                                from connections: [AVCaptureConnection], error: (any Error)?) {
        continuation?.resume(returning: error == nil ? url : nil)
        continuation = nil
    }
}

// MARK: - Camera preview

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewUIView {
        CameraPreviewUIView(session: session)
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {}
}

final class CameraPreviewUIView: UIView {
    init(session: AVCaptureSession) {
        super.init(frame: .zero)
        backgroundColor = .black
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        layer.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        (layer.sublayers?.first as? AVCaptureVideoPreviewLayer)?.frame = bounds
    }
}
