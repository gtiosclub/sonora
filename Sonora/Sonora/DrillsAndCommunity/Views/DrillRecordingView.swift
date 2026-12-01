//
//  DrillRecordingView.swift
//  Sonora
//
//  Records the user's response to a drill, analyzes it, and only then completes the
//  drill (saves it with the transcript and score, awards XP and streak).
//  Flow: ready -> recording -> review (re-record or submit) -> analyzing -> done.
//

import SwiftUI
import AVFoundation

/// What the recording screen needs to know about the drill on screen. Taken when the
/// recorder opens, so the drill can't change while the user is answering it.
struct DrillRecordingRequest: Identifiable {
    /// New for each opening of the recorder (a retry gets a fresh recorder).
    let id = UUID()
    let mode: Session.Mode
    let kind: any DrillKind
    let prompt: String
    let coachNote: String
    let sourceSession: Session?
    let responseMode: DrillResponseMode
}

struct DrillRecordingView: View {
    let request: DrillRecordingRequest
    /// Called with the saved drill once the response was analyzed and the drill completed.
    var onComplete: (DrillCompletionService.Outcome) -> Void

    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var model: DrillRecordingModel
    @State private var confirmDiscard = false

    init(request: DrillRecordingRequest, onComplete: @escaping (DrillCompletionService.Outcome) -> Void) {
        self.request = request
        self.onComplete = onComplete
        _model = State(initialValue: DrillRecordingModel(responseMode: request.responseMode))
    }

    var body: some View {
        VStack(spacing: 18) {
            topBar
            taskCard
            stage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            statusLine
            controls
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(HomeColor.background.ignoresSafeArea())
        .task { await model.prepare() }
        .onDisappear { model.tearDown() }
        .confirmationDialog("Discard this recording?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { close() }
        } message: {
            Text("Your drill won't be saved.")
        }
        .interactiveDismissDisabled(model.hasRecording || model.isBusy)
    }

    // MARK: - Pieces

    private var topBar: some View {
        SonoraTopBar(title: request.kind.title) {
            Button {
                if model.hasRecording { confirmDiscard = true } else { close() }
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .disabled(model.isSaving)
        } trailing: {
            Color.clear.frame(width: 44, height: 44)
        }
    }

    private var taskCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your task", systemImage: request.kind.icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(HomeColor.purple)
            Text(request.kind.instruction)
                .font(.system(size: 15))
                .foregroundStyle(HomeColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if !request.prompt.isEmpty {
                Text(request.prompt)
                    .font(.system(size: 13))
                    .foregroundStyle(HomeColor.inactive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .drillCard()
    }

    @ViewBuilder
    private var stage: some View {
        if request.responseMode == .video, let camera = model.camera, model.cameraReady {
            CameraPreview(session: camera.session)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .overlay(alignment: .topLeading) {
                    if model.isRecording { recordingBadge.padding(12) }
                }
        } else {
            TimelineView(.animation(minimumInterval: 0.05, paused: !model.isRecording)) { _ in
                let level = model.isRecording ? model.audioLevel : 0
                ZStack {
                    Circle()
                        .fill(HomeColor.lavender.opacity(0.35))
                        .frame(width: 150 + 90 * level, height: 150 + 90 * level)
                    Circle()
                        .fill(model.isRecording ? Color(hex: 0xE2553A) : HomeColor.purple)
                        .frame(width: 120, height: 120)
                    Image(systemName: model.isRecording ? "waveform" : "mic.fill")
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .animation(.easeOut(duration: 0.1), value: level)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var recordingBadge: some View {
        HStack(spacing: 6) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Text("REC").font(.caption.weight(.bold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.black.opacity(0.5), in: Capsule())
    }

    /// Timer while recording, otherwise the current hint, progress step or error.
    private var statusLine: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            Group {
                switch model.phase {
                case .preparing:
                    Text("Getting ready…")
                case .ready:
                    Text("Speak for at least \(DrillRecordingModel.minimumSeconds) seconds, up to \(DrillRecordingModel.maximumSeconds / 60) minutes.")
                case .recording(let start):
                    let elapsed = context.date.timeIntervalSince(start)
                    Text("\(elapsed.asClock) / \(Double(DrillRecordingModel.maximumSeconds).asClock)")
                        .monospacedDigit()
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(HomeColor.text)
                case .recorded(_, let seconds):
                    Text("Recorded \(seconds.asClock). Submit it for feedback, or record again.")
                case .analyzing(let step):
                    HStack(spacing: 8) {
                        ProgressView().tint(HomeColor.purple)
                        Text(step)
                    }
                case .failed(let message):
                    Text(message).foregroundStyle(Color(hex: 0xB4581F))
                }
            }
            .font(.subheadline)
            .foregroundStyle(HomeColor.inactive)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch model.phase {
        case .preparing, .analyzing:
            Button("Start recording") {}
                .buttonStyle(DrillPrimaryButtonStyle())
                .disabled(true)
        case .ready:
            Button {
                Task { await model.startRecording() }
            } label: {
                Label("Start recording", systemImage: "record.circle")
            }
            .buttonStyle(DrillPrimaryButtonStyle())
        case .recording:
            Button {
                Task { await model.stopRecording() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(DrillPrimaryButtonStyle())
        case .recorded:
            VStack(spacing: 12) {
                Button {
                    Task { await submit() }
                } label: {
                    Label("Submit for feedback", systemImage: "paperplane.fill")
                }
                .buttonStyle(DrillPrimaryButtonStyle())
                rerecordButton
            }
        case .failed:
            VStack(spacing: 12) {
                if model.canRetryAnalysis {
                    Button {
                        Task { await submit() }
                    } label: {
                        Label("Try again", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DrillPrimaryButtonStyle())
                    rerecordButton
                } else {
                    Button {
                        Task { await model.reset() }
                    } label: {
                        Label("Record again", systemImage: "record.circle")
                    }
                    .buttonStyle(DrillPrimaryButtonStyle())
                }
            }
        }
    }

    private var rerecordButton: some View {
        Button("Record again") { Task { await model.reset() } }
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(HomeColor.purple)
    }

    // MARK: - Actions

    private func submit() async {
        guard let userId = auth.userID else { return }
        if let outcome = await model.submit(userId: userId, request: request) {
            onComplete(outcome)
            close()
        }
    }

    private func close() {
        model.tearDown()
        dismiss()
    }
}

// MARK: - Model

@MainActor
@Observable
final class DrillRecordingModel {
    enum Phase: Equatable {
        case preparing
        case ready
        case recording(started: Date)
        case recorded(URL, seconds: Double)
        case analyzing(String)
        case failed(String)
    }

    static let minimumSeconds = 10
    static let maximumSeconds = 120
    /// Fewer words than this and the response is treated as not spoken.
    static let minimumWords = 8

    private(set) var phase: Phase = .preparing
    private(set) var cameraReady = false
    private(set) var canRetryAnalysis = false

    let responseMode: DrillResponseMode
    private(set) var camera: DrillCameraRecorder?
    private let audio = DrillAudioRecorder()
    /// The last finished recording, kept so a failed analysis can be retried.
    private var recording: (url: URL, seconds: Double)?
    /// Where the current recording was uploaded, so retrying a failed save doesn't
    /// upload it again.
    private var uploadedPath: String?
    private var autoStop: Task<Void, Never>?

    init(responseMode: DrillResponseMode) {
        self.responseMode = responseMode
        if responseMode == .video { camera = DrillCameraRecorder() }
    }

    var isRecording: Bool { if case .recording = phase { true } else { false } }
    var hasRecording: Bool { isRecording || recording != nil }
    var isBusy: Bool { if case .analyzing = phase { true } else { false } }
    var isSaving: Bool { isBusy }
    var audioLevel: Double { audio.level }

    func prepare() async {
        guard phase == .preparing else { return }
        if let camera {
            do {
                try await camera.prepare()
                cameraReady = true
            } catch {
                phase = .failed(error.localizedDescription)
                return
            }
        }
        phase = .ready
    }

    func startRecording() async {
        do {
            if let camera {
                camera.startRecording()
            } else {
                try await audio.start()
            }
            let started = Date()
            phase = .recording(started: started)
            autoStop = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.maximumSeconds))
                guard !Task.isCancelled else { return }
                await self?.stopRecording()
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func stopRecording() async {
        guard case .recording(let started) = phase else { return }
        autoStop?.cancel()
        let seconds = Date().timeIntervalSince(started)

        let url: URL?
        if let camera {
            url = try? await camera.stopRecording()
        } else {
            url = audio.stop()
        }
        guard let url else {
            phase = .failed("The recording didn't save. Try again.")
            return
        }
        guard seconds >= Double(Self.minimumSeconds) else {
            try? FileManager.default.removeItem(at: url)
            canRetryAnalysis = false
            phase = .failed("That was only \(Int(seconds)) seconds. Record at least \(Self.minimumSeconds) seconds to complete the drill.")
            return
        }
        recording = (url, seconds)
        uploadedPath = nil
        phase = .recorded(url, seconds: seconds)
    }

    /// Throws away the current recording and goes back to ready.
    func reset() async {
        if let url = recording?.url { try? FileManager.default.removeItem(at: url) }
        recording = nil
        uploadedPath = nil
        canRetryAnalysis = false
        if camera != nil, !cameraReady {
            phase = .preparing
            await prepare()
        } else {
            phase = .ready
        }
    }

    /// Analyzes the recording and, if it holds a real spoken response, completes the
    /// drill. Returns nil (and shows why) if it couldn't.
    func submit(userId: String, request: DrillRecordingRequest) async -> DrillCompletionService.Outcome? {
        guard let recording else { return nil }
        canRetryAnalysis = false
        phase = .analyzing("Listening to your response…")

        let result: SessionAnalyzer.Result
        do {
            result = try await SessionAnalyzer().analyze(videoURL: recording.url,
                                                         speechType: request.mode.speechType)
        } catch {
            canRetryAnalysis = true
            phase = .failed("Couldn't analyze your response: \(error.localizedDescription)")
            return nil
        }

        let words = result.transcript.words
        guard words.count >= Self.minimumWords else {
            phase = .failed("We couldn't hear enough of a response. Speak clearly for the whole drill and try again.")
            return nil
        }

        // Keep the recording so it can be replayed in Past drills and posted.
        // Best-effort: the drill still saves if the upload fails.
        if uploadedPath == nil {
            phase = .analyzing("Saving your recording…")
            let ext = recording.url.pathExtension.isEmpty ? "m4a" : recording.url.pathExtension
            let path = "drills/\(userId)/\(UUID().uuidString).\(ext)"
            do {
                try await RecordingUploader.upload(file: recording.url, path: path)
                uploadedPath = path
            } catch {
                print("Drill recording upload failed: \(error)")
            }
        }

        phase = .analyzing("Saving your drill…")
        let scores = result.report.scores
        let target = request.sourceSession?.sessionSkillScore?.weakest
        let skillScore = target.flatMap { Self.score(named: $0.name, in: scores) } ?? result.overall
        let improvement = target.map { skillScore - $0.score } ?? 0

        do {
            let outcome = try await DrillCompletionService.complete(
                userId: userId,
                mode: request.mode,
                kind: request.kind,
                prompt: request.prompt,
                coachNote: request.coachNote,
                sourceSession: request.sourceSession,
                duration: recording.seconds,
                transcript: words.map(\.text).joined(separator: " "),
                results: Self.resultsText(scores, overall: result.overall, summary: result.report.summary),
                skillScore: skillScore,
                improvement: improvement,
                recordingPath: uploadedPath,
                recordingIsVideo: camera != nil
            )
            try? FileManager.default.removeItem(at: recording.url)
            self.recording = nil
            uploadedPath = nil
            return outcome
        } catch {
            canRetryAnalysis = true
            phase = .failed("Couldn't save your drill: \(error.localizedDescription)")
            return nil
        }
    }

    func tearDown() {
        autoStop?.cancel()
        if isRecording { audio.discard() }
        camera?.shutDown()
    }

    // MARK: Helpers

    /// The response's score on one skill ("Content", "Clarity", "Confidence", "Engagement").
    private static func score(named name: String, in scores: SessionScores) -> Int? {
        switch name.lowercased() {
        case "content": scores.content
        case "clarity": scores.clarity
        case "confidence": scores.confidence
        case "engagement", "engaging": scores.engagement
        default: nil
        }
    }

    /// "Overall 78 · Clarity 80 · Confidence 74 · Engaging 70 · Content 82", then the summary.
    private static func resultsText(_ scores: SessionScores, overall: Int, summary: String) -> String {
        var parts = ["Overall \(overall)", "Clarity \(scores.clarity)",
                     "Confidence \(scores.confidence)", "Engaging \(scores.engagement)"]
        if let content = scores.content { parts.append("Content \(content)") }
        let line = parts.joined(separator: " · ")
        let summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return summary.isEmpty ? line : "\(line)\n\n\(summary)"
    }
}

// MARK: - Camera preview

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
