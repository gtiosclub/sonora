//
//  Agora.swift
//  Sonora
//
//  Created by Nabiha Khalid on 16/11/26.
//

import Foundation
import Combine
import AgoraRtcKit

final class AgoraManager: NSObject, ObservableObject {
    
    private let appID = "e9a54e78c1954ced8c3cfe95b8bb3cfc"
    private var agoraKit: AgoraRtcEngineKit!
    
    private var recorders: [AgoraMediaRecorder] = []
    private var currentChannel = ""
    private var shouldRecord = false
    private(set) var localFile: URL?
    private(set) var remoteFile: URL?

    @Published var remoteUID: UInt?

    override init() {
        super.init()

        agoraKit = AgoraRtcEngineKit.sharedEngine(
            withAppId: appID,
            delegate: self
        )

        agoraKit.enableVideo()
    }

    private let tokenURL = "https://tokengenerator-eight.vercel.app/api/token"

    private func fetchToken(channelName: String) async throws -> String {
        var comps = URLComponents(string: tokenURL)!
        comps.queryItems = [
            URLQueryItem(name: "channel", value: channelName),
            URLQueryItem(name: "uid", value: "0")
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        struct TokenResponse: Decodable { let token: String }
        return try JSONDecoder().decode(TokenResponse.self, from: data).token
    }

    func joinChannel(channelName: String, record:Bool ) {
        Task {
            do {
                let token = try await fetchToken(channelName: channelName)
                await MainActor.run { self.join(channelName: channelName, token: token) }
            } catch {
                print("Agora token fetch failed:", error)
            }
        }
        currentChannel = channelName
        shouldRecord = record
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
        config.maxDurationMs = 30 * 60 * 1000      // default is only 2 minutes
        recorder.startRecording(config)
        recorders.append(recorder)
        return url
    }

    func stopRecording() async -> (local: URL?, remote: URL?) {
        guard !recorders.isEmpty else { return (nil, nil) }
        recorders.forEach { $0.stopRecording() }
        try? await Task.sleep(nanoseconds: 1_000_000_000)   // let files finish writing
        recorders.forEach { agoraKit.destroy($0) }
        recorders.removeAll()
        defer { localFile = nil; remoteFile = nil; shouldRecord = false }
        return (localFile, remoteFile)
    }

    func leaveChannel() {
        agoraKit.leaveChannel(nil)
        agoraKit.stopPreview()
        remoteUID = nil
    }
    
    deinit {
        AgoraRtcEngineKit.destroy()   // releases the engine and camera/mic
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
    func mediaRecorder(_ recorder: AgoraMediaRecorder, stateDidChanged channelId: String, uid: UInt, state: AgoraMediaRecorderState, reason: AgoraMediaRecorderReasonCode) {
    }
    
    func mediaRecorder(_ recorder: AgoraMediaRecorder, informationDidUpdated channelId: String, uid: UInt, info: AgoraMediaRecorderInfo) {
    }
}

extension AgoraManager: AgoraRtcEngineDelegate {

    func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinChannel channel: String,
                   withUid uid: UInt, elapsed: Int) {
        if shouldRecord, localFile == nil {
            localFile = startRecorder(uid: uid, fileName: "\(channel)-me.mp4")
        }
    }
    
    func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinedOfUid uid: UInt, elapsed: Int) {
        DispatchQueue.main.async { self.remoteUID = uid }
        if shouldRecord, remoteFile == nil {
            remoteFile = startRecorder(uid: uid, fileName: "\(currentChannel)-partner.mp4")
        }
    }

    func rtcEngine(_ engine: AgoraRtcEngineKit, didOfflineOfUid uid: UInt,
                   reason: AgoraUserOfflineReason) {
        DispatchQueue.main.async { self.remoteUID = nil }
    }
}
