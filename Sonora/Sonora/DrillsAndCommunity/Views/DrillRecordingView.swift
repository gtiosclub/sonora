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
    /// The skill a focus drill targets and its score in the source session. nil =
    /// target the source session's weakest skill.
    var focus: (skill: String, sessionScore: Int)? = nil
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
        VStack(spacing: 16) {
            topBar
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                timer(elapsed: elapsed(at: context.date))
            }
            promptCard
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

    private static let maxSeconds = Double(DrillRecordingModel.maximumSeconds)
    private static let green = Color(hex: 0x8B9A56)

    private var topBar: some View {
        SonoraTopBar(title: request.kind.title) {
            Button {
                if model.hasRecording { confirmDiscard = true } else { close() }
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.regular))
                    .foregroundStyle(HomeColor.inactive)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .disabled(model.isSaving)
        } trailing: {
            Color.clear.frame(width: 44, height: 44)
        }
    }

    /// Seconds recorded so far (live while recording, the take's length afterwards).
    private func elapsed(at now: Date) -> Double {
        switch model.phase {
        case .recording(let start): min(now.timeIntervalSince(start), Self.maxSeconds)
        case .recorded(_, let seconds): seconds
        case .analyzing: model.recordedSeconds
        default: 0
        }
    }

    /// Progress bar, time limit, and the big countdown.
    private func timer(elapsed: Double) -> some View {
        let remaining = max(0, Self.maxSeconds - elapsed)
        return VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HomeColor.lavender)
                    Capsule().fill(Self.green)
                        .frame(width: geo.size.width * min(1, elapsed / Self.maxSeconds))
                }
            }
            .frame(height: 8)
            Text("\(DrillRecordingModel.maximumSeconds / 60) minutes")
                .font(.system(size: 13))
                .foregroundStyle(HomeColor.text.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .trailing)

            Text(Self.countdown(remaining))
                .font(.system(size: 76, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(HomeColor.text)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text("seconds remaining")
                .font(.system(size: 15))
                .foregroundStyle(HomeColor.text.opacity(0.75))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(remaining.rounded(.up))) seconds remaining")
    }

    /// "02:00"
    private static func countdown(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// The question to answer, with the drill's instruction as a tip.
    private var promptCard: some View {
        let hasPrompt = !request.prompt.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Text(hasPrompt ? request.prompt : request.kind.instruction)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(HomeColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if hasPrompt {
                Text(request.kind.instruction)
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.text.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 20, tint: HomeColor.lavender)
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
            // Tuxley listens; the halo follows the voice while recording.
            TimelineView(.animation(minimumInterval: 0.05, paused: !model.isRecording)) { _ in
                let level = model.isRecording ? model.audioLevel : 0
                ZStack {
                    Circle()
                        .fill(HomeColor.lavender.opacity(0.35))
                        .frame(width: 96 + 70 * level, height: 96 + 70 * level)
                    Tuxley(mood: .happy)
                        .frame(height: 96)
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

    /// "Recording in progress" while recording, otherwise the current hint, progress
    /// step or error.
    private var statusLine: some View {
        Group {
            switch model.phase {
            case .preparing:
                Text("Getting ready…")
            case .ready:
                Text("Speak for at least \(DrillRecordingModel.minimumSeconds) seconds, up to \(DrillRecordingModel.maximumSeconds / 60) minutes.")
            case .recording:
                HStack(spacing: 8) {
                    Circle().fill(HomeColor.orange).frame(width: 9, height: 9)
                    Text("Recording in progress")
                        .foregroundStyle(HomeColor.text.opacity(0.8))
                }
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

    @ViewBuilder
    private var controls: some View {
        switch model.phase {
        case .preparing, .analyzing:
            recordButton(icon: "mic.fill", label: "Start recording") {}
                .disabled(true)
                .opacity(0.5)
        case .ready:
            recordButton(icon: "mic.fill", label: "Start recording") {
                Task { await model.startRecording() }
            }
        case .recording:
            recordButton(icon: "stop.fill", label: "Stop") {
                Task { await model.stopRecording() }
            }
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

    /// The big round green button (start / stop), with its label under it.
    private func recordButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 96, height: 96)
                    .background(Self.green, in: Circle())
                Text(label)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HomeColor.text.opacity(0.8))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
    /// The drill document ID for the current recording, so retrying a failed save
    /// overwrites the first attempt instead of adding a second drill.
    private var drillID = UUID().uuidString
    private var autoStop: Task<Void, Never>?

    /// Added to the feedback when the response was transcribed offline.
    static let offlineNote = "Scored offline with on-device transcription, so filler words like \"um\" may be undercounted."

    init(responseMode: DrillResponseMode) {
        self.responseMode = responseMode
        if responseMode == .video { camera = DrillCameraRecorder() }
    }

    var isRecording: Bool { if case .recording = phase { true } else { false } }
    var hasRecording: Bool { isRecording || recording != nil }
    var isBusy: Bool { if case .analyzing = phase { true } else { false } }
    var isSaving: Bool { isBusy }
    var audioLevel: Double { audio.level }
    /// Length of the last finished take (0 if none).
    var recordedSeconds: Double { recording?.seconds ?? 0 }

    func prepare() async {
        guard phase == .preparing else { return }
        // Fetch the on-device speech model now, while online, so analysis can fall back
        // to it if Deepgram can't be reached later. No-op once it's installed.
        Task.detached(priority: .utility) { try? await OnDeviceTranscriber().prepare() }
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
        drillID = UUID().uuidString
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
            // Falls back to on-device transcription if Deepgram can't be reached.
            result = try await SessionAnalyzer().analyze(videoURL: recording.url,
                                                         speechType: request.mode.speechType,
                                                         onDeviceFallback: true)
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
        // Offline result: say so in the written feedback, since fillers may be missed.
        // (An empty summary falls back to the coach note, so keep that in front of the note.)
        var summary = result.report.summary
        if result.transcribedOnDevice {
            let base = summary.isEmpty ? request.coachNote : summary
            summary = base.isEmpty ? Self.offlineNote : "\(base)\n\n\(Self.offlineNote)"
        }
        let target = request.focus.map { (name: $0.skill, score: $0.sessionScore) }
            ?? request.sourceSession?.sessionSkillScore?.weakest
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
                focusSkill: request.focus.map { Skill(id: $0.skill.lowercased(), score: $0.sessionScore, summary: "") },
                duration: recording.seconds,
                transcript: words.map(\.text).joined(separator: " "),
                summary: summary,
                results: Self.resultsText(scores, overall: result.overall, summary: summary),
                skillScore: skillScore,
                scores: scores,
                improvement: improvement,
                recordingPath: uploadedPath,
                recordingIsVideo: camera != nil,
                id: drillID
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
