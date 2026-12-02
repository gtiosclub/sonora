import Foundation
import Combine
import AVFoundation
import AgoraRtcKit

struct RecordedFiles: Sendable {
    var local: URL?
    var remote: URL?
    var remoteOffset: TimeInterval = 0
    /// Wall-clock moment each recorder started, so analysis can map a session turn
    /// boundary into an offset within each clip. `localStart` = the recording device's
    /// own clip; `remoteStart` = the partner's clip (received stream).
    var localStart: Date?
    var remoteStart: Date?
}

final class AgoraManager: NSObject, ObservableObject {
    static let shared = AgoraManager()

    private let appID = "e9a54e78c1954ced8c3cfe95b8bb3cfc"
    private let tokenURL = "https://tokengenerator-eight.vercel.app/api/token"
    private var agoraKit: AgoraRtcEngineKit!

    @Published var remoteUID: UInt?

    private var recorders: [AgoraMediaRecorder] = []
    private var currentChannel = ""
    private var shouldRecord = false
    private var isJoined = false
    private var localFile: URL?
    private var remoteFile: URL?
    private var localStart: Date?
    private var remoteStart: Date?

    nonisolated let nudgeEngine = LiveNudgeEngine()

    private override init() {
        super.init()
        agoraKit = AgoraRtcEngineKit.sharedEngine(withAppId: appID, delegate: self)
        agoraKit.enableVideo()
        agoraKit.setVideoFrameDelegate(self)                                   // new
        agoraKit.enableAudioVolumeIndication(500, smooth: 3, reportVad: false) // new
    }
    // no deinit: the engine lives for the whole app

    /// Call early (e.g. on the match screen) so the engine and permissions are ready.
    static func prepare() async {
        _ = shared
        _ = await requestPermissions()
    }

    static func requestPermissions() async -> Bool {
        let cam = await AVCaptureDevice.requestAccess(for: .video)
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        return cam && mic
    }

    private func fetchToken(channelName: String) async throws -> String {
        var comps = URLComponents(string: tokenURL)!
        comps.queryItems = [
            URLQueryItem(name: "channel", value: channelName),
            URLQueryItem(name: "uid", value: "0")
        ]
        var request = URLRequest(url: comps.url!)
        request.timeoutInterval = 10
        let (data, _) = try await URLSession.shared.data(for: request)
        struct TokenResponse: Decodable { let token: String }
        return try JSONDecoder().decode(TokenResponse.self, from: data).token
    }

    func joinChannel(channelName: String, record: Bool) {
        guard !isJoined else { return }          // ignore double calls
        isJoined = true
        currentChannel = channelName
        shouldRecord = record
        localFile = nil; remoteFile = nil
        localStart = nil; remoteStart = nil
        DispatchQueue.main.async { self.remoteUID = nil }

        Task {
            do {
                let token = try await fetchToken(channelName: channelName)
                await MainActor.run { self.join(channelName: channelName, token: token) }
            } catch {
                print("Agora token fetch failed:", error)
                await MainActor.run { self.isJoined = false }
            }
        }
    }

    private func join(channelName: String, token: String) {
        let options = AgoraRtcChannelMediaOptions()
        options.channelProfile = .communication
        options.clientRoleType = .broadcaster
        options.publishCameraTrack = true
        options.publishMicrophoneTrack = true
        options.autoSubscribeAudio = true
        options.autoSubscribeVideo = true
        agoraKit.joinChannel(byToken: token, channelId: channelName, uid: 0, mediaOptions: options)
    }

    private func startRecorder(uid: UInt, fileName: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)

        let info = AgoraRecorderStreamInfo()
        info.channelId = currentChannel
        info.uid = uid
        guard let recorder = agoraKit.createMediaRecorder(withInfo: info) else { return nil }
        recorder.setMediaRecorderDelegate(self)

        let config = AgoraMediaRecorderConfiguration()
        config.storagePath = url.path
        config.containerFormat = .MP4
        config.streamType = .both
        config.maxDurationMs = 30 * 60 * 1000
        recorder.startRecording(config)
        recorders.append(recorder)
        return url
    }

    func stopRecording() async -> RecordedFiles {
        guard !recorders.isEmpty else { return RecordedFiles() }
        recorders.forEach { $0.stopRecording() }
        try? await Task.sleep(nanoseconds: 2_000_000_000)   // let files finish writing
        recorders.forEach { agoraKit.destroy($0) }
        recorders.removeAll()

        let offset = max(0, (remoteStart ?? Date()).timeIntervalSince(localStart ?? Date()))
        let result = RecordedFiles(local: localFile, remote: remoteFile, remoteOffset: offset,
                                   localStart: localStart, remoteStart: remoteStart)
        localFile = nil; remoteFile = nil; shouldRecord = false
        return result
    }

    func leaveChannel() {
        guard isJoined else { return }
        isJoined = false
        agoraKit.stopPreview()
        agoraKit.leaveChannel(nil)
        DispatchQueue.main.async { self.remoteUID = nil }
    }

    func setupLocalVideo(view: UIView) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = 0
        canvas.view = view
        canvas.renderMode = .hidden
        agoraKit.setupLocalVideo(canvas)
        agoraKit.startPreview()
    }

    func setupRemoteVideo(uid: UInt, view: UIView) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = uid
        canvas.view = view
        canvas.renderMode = .hidden
        agoraKit.setupRemoteVideo(canvas)
    }
}

extension AgoraManager: AgoraMediaRecorderDelegate {
    func mediaRecorder(_ recorder: AgoraMediaRecorder, stateDidChanged channelId: String, uid: UInt, state: AgoraMediaRecorderState, reason: AgoraMediaRecorderReasonCode) {}
    func mediaRecorder(_ recorder: AgoraMediaRecorder, informationDidUpdated channelId: String, uid: UInt, info: AgoraMediaRecorderInfo) {}
}

extension AgoraManager: AgoraVideoFrameDelegate {
    nonisolated func onCapture(_ videoFrame: AgoraOutputVideoFrame, sourceType: AgoraVideoSourceType) -> Bool {
        if let buffer = videoFrame.pixelBuffer {
            nudgeEngine.process(pixelBuffer: buffer, rotation: videoFrame.rotation)
        } else {
            nudgeEngine.missingBuffer()          // new
        }
        return true
    }
    nonisolated func getVideoFormatPreference() -> AgoraVideoFormat { .cvPixelNV12 }
    nonisolated func getVideoFrameProcessMode() -> AgoraVideoFrameProcessMode { .readOnly }
    nonisolated func getObservedFramePosition() -> AgoraVideoFramePosition { .postCapture }
}

extension AgoraManager: AgoraRtcEngineDelegate {
    func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinChannel channel: String, withUid uid: UInt, elapsed: Int) {
        if shouldRecord, localFile == nil {
            localFile = startRecorder(uid: uid, fileName: "\(channel)-me.mp4")
            localStart = Date()
        }
    }

    func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinedOfUid uid: UInt, elapsed: Int) {
        DispatchQueue.main.async { self.remoteUID = uid }
        if shouldRecord, remoteFile == nil {
            remoteFile = startRecorder(uid: uid, fileName: "\(currentChannel)-partner.mp4")
            remoteStart = Date()
        }
    }
    
    func rtcEngine(_ engine: AgoraRtcEngineKit, reportAudioVolumeIndicationOfSpeakers speakers: [AgoraRtcAudioVolumeInfo], totalVolume: Int) {
        if let me = speakers.first(where: { $0.uid == 0 }) {   // uid 0 = local user
            nudgeEngine.localVolume(Int(me.volume))
        }
    }

    func rtcEngine(_ engine: AgoraRtcEngineKit, didOfflineOfUid uid: UInt, reason: AgoraUserOfflineReason) {
        DispatchQueue.main.async { self.remoteUID = nil }
    }
}
