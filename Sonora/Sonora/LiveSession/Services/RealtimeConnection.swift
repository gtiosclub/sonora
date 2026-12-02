//
//  RealtimeConnection.swift
//  Sonora
//

//  The WebRTC link to the OpenAI Realtime API used by the AI debate.
//
//  Adapted from the RealtimeAPI package's `WebRTCConnector` (swift-realtime-openai,
//  MIT, Miguel Piedrafita). That connector ends its whole event stream on the first
//  server event it can't decode, and the current API sends two of those in every debate:
//  - `conversation.item.input_audio_transcription.completed`: its `usage` no longer has
//    the `cached_tokens` field the package expects, so the call dropped the moment the
//    user's first sentence was transcribed.
//  - `output_audio_buffer.cleared`: sent when the AI is cut off (cross-ex interruptions,
//    a turn ending mid-sentence); the package doesn't know it at all.
//  This version patches those two and skips anything else it can't read, so one odd
//  event never ends the debate.
//

import AVFAudio
import Foundation
@preconcurrency import LiveKitWebRTC
import OSLog
import RealtimeAPI

nonisolated final class RealtimeConnection: NSObject, @unchecked Sendable {
    enum State: Equatable {
        case connecting, connected, disconnected
    }

    enum ConnectionError: LocalizedError {
        case missingAudioPermission
        case failedToCreatePeerConnection
        case failedToCreateDataChannel
        case invalidKey
        case badServerResponse(Int)
        case notConnected

        var errorDescription: String? {
            switch self {
            case .missingAudioPermission: "Sonora needs microphone access to debate the AI."
            case .failedToCreatePeerConnection, .failedToCreateDataChannel: "Couldn't set up the audio call."
            case .invalidKey: "The AI key was rejected."
            case .badServerResponse(let code): "OpenAI answered with an error (\(code))."
            case .notConnected: "The call isn't connected."
            }
        }
    }

    /// Shows in Xcode's console and Console.app (`print` doesn't reach a device's log).
    static let log = Logger(subsystem: "Sonora", category: "Realtime")

    /// Server events, in order. Finishes when the call ends.
    let events: AsyncStream<ServerEvent>

    private let continuation: AsyncStream<ServerEvent>.Continuation
    private let connection: LKRTCPeerConnection
    private let audioTrack: LKRTCAudioTrack
    private let dataChannel: LKRTCDataChannel

    private let lock = NSLock()
    private var _state: State = .connecting

    var state: State { lock.withLock { _state } }
    var isMuted: Bool { !audioTrack.isEnabled }

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    /// Same audio setup as the default factory, plus `RealtimeMicTap` on the capture path
    /// so the debate recording gets exactly the mic audio sent to OpenAI.
    private static let factory: LKRTCPeerConnectionFactory = {
        LKRTCInitializeSSL()

        // WebRTC sets up the audio session itself when playback starts, and its default
        // (voiceChat, no speaker option) sends the AI's voice to the quiet earpiece. Make
        // its default match ours: loudspeaker unless headphones or Bluetooth are connected.
        let audio = LKRTCAudioSessionConfiguration.webRTC()
        audio.category = AVAudioSession.Category.playAndRecord.rawValue
        audio.mode = AVAudioSession.Mode.videoChat.rawValue
        audio.categoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        LKRTCAudioSessionConfiguration.setWebRTC(audio)

        return LKRTCPeerConnectionFactory(
            audioDeviceModuleType: .platformDefault,
            bypassVoiceProcessing: false,
            encoderFactory: nil,
            decoderFactory: nil,
            audioProcessingModule: audioProcessing
        )
    }()

    /// Hands the processed mic audio to `RealtimeMicTap` for the recording. Kept for the
    /// app's lifetime: the factory only retains the native module, and the mic tap is
    /// called through this object, so if it were freed the tap would silently stop.
    private static let audioProcessing = LKRTCDefaultAudioProcessingModule(
        config: nil,
        capturePostProcessingDelegate: RealtimeMicTap.shared,
        renderPreProcessingDelegate: nil
    )

    /// Logs which echo/noise/gain/high-pass processing is actually running.
    static func logAudioProcessingState() {
        let state = factory.audioProcessingState
        func describe(_ c: LKRTCAudioProcessingComponentState) -> String {
            "software \(c.isSoftwareActive), platform \(c.isPlatformActive), effective \(c.effective.rawValue)"
        }
        log.debug("""
            Audio processing: APM \(state.hasAudioProcessingModule); \
            AEC [\(describe(state.echoCancellation), privacy: .public)] \
            NS [\(describe(state.noiseSuppression), privacy: .public)] \
            AGC [\(describe(state.autoGainControl), privacy: .public)] \
            HPF [\(describe(state.highPassFilter), privacy: .public)]
            """)
    }

    /// Opens the call: `request` is the POST to /v1/realtime/calls with the ephemeral key.
    static func connect(using request: URLRequest) async throws -> RealtimeConnection {
        guard AVAudioApplication.shared.recordPermission == .granted else {
            throw ConnectionError.missingAudioPermission
        }
        let connection = try make()
        do {
            try await connection.handshake(using: request)
        } catch {
            connection.disconnect()
            throw error
        }
        configureAudioSession()
        return connection
    }

    private init(connection: LKRTCPeerConnection, audioTrack: LKRTCAudioTrack, dataChannel: LKRTCDataChannel) {
        self.connection = connection
        self.audioTrack = audioTrack
        self.dataChannel = dataChannel
        (events, continuation) = AsyncStream.makeStream(of: ServerEvent.self)
        super.init()
        connection.delegate = self
        dataChannel.delegate = self
    }

    deinit {
        disconnect()
    }

    func send(_ event: ClientEvent) throws {
        guard dataChannel.readyState == .open else { throw ConnectionError.notConnected }
        dataChannel.sendData(LKRTCDataBuffer(data: try encoder.encode(event), isBinary: false))
    }

    func disconnect() {
        setState(.disconnected)
        connection.close()
        continuation.finish()
    }

    func toggleMute() {
        audioTrack.isEnabled.toggle()
    }

    // MARK: - Setup

    private func setState(_ state: State) {
        lock.withLock { if _state != .disconnected { _state = state } }
    }

    private static func configureAudioSession() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try audioSession.setMode(.videoChat)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            RealtimeConnection.log.error("Couldn't configure the audio session: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handshake(using request: URLRequest) async throws {
        let offer = try await connection.offer(for: LKRTCMediaConstraints(
            mandatoryConstraints: ["levelControl": "true"], optionalConstraints: nil))
        try await connection.setLocalDescription(offer)

        var request = request
        request.httpBody = connection.localDescription?.sdp.data(using: .utf8)
        request.setValue("application/sdp", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 201, let answer = String(data: data, encoding: .utf8) else {
            if status == 401 { throw ConnectionError.invalidKey }
            Self.log.error("Call setup failed (\(status)): \(String(data: data, encoding: .utf8) ?? "", privacy: .public)")
            throw ConnectionError.badServerResponse(status)
        }
        try await connection.setRemoteDescription(LKRTCSessionDescription(type: .answer, sdp: answer))
    }

    // MARK: - Decoding

    /// Same shape the package expects for `usage`; the transcription event's real one
    /// is missing fields, and nothing here reads it.
    private static let placeholderUsage: [String: Any] = [
        "total_tokens": 0, "input_tokens": 0, "output_tokens": 0,
        "input_token_details": [
            "text_tokens": 0, "audio_tokens": 0, "cached_tokens": 0,
            "cached_tokens_details": ["text_tokens": 0, "audio_tokens": 0],
        ],
        "output_token_details": ["text_tokens": 0, "audio_tokens": 0],
    ]

    private func decode(_ data: Data) -> ServerEvent? {
        if let event = try? decoder.decode(ServerEvent.self, from: data) { return event }

        guard var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return nil }

        switch type {
        case "output_audio_buffer.cleared":
            // The AI's audio was cut off: to the app that's the same as it stopping.
            return .outputAudioBufferStopped(
                eventId: json["event_id"] as? String ?? "",
                responseId: json["response_id"] as? String ?? ""
            )
        case "conversation.item.input_audio_transcription.completed":
            json["usage"] = Self.placeholderUsage
            if let patched = try? JSONSerialization.data(withJSONObject: json),
               let event = try? decoder.decode(ServerEvent.self, from: patched) {
                return event
            }
        default:
            break
        }
        Self.log.error("Skipped an event it couldn't read: \(String(String(data: data, encoding: .utf8)?.prefix(300) ?? ""), privacy: .public)")
        return nil
    }
}

nonisolated private extension RealtimeConnection {
    static func make() throws -> RealtimeConnection {
        guard let connection = Self.factory.peerConnection(
            with: LKRTCConfiguration(),
            constraints: LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil),
            delegate: nil
        ) else { throw ConnectionError.failedToCreatePeerConnection }

        let source = Self.factory.audioSource(with: LKRTCMediaConstraints(
            mandatoryConstraints: [
                "googNoiseSuppression": "true", "googHighpassFilter": "true",
                "googEchoCancellation": "true", "googAutoGainControl": "true",
            ],
            optionalConstraints: nil
        ))
        let audioTrack = Self.factory.audioTrack(with: source, trackId: "local_audio")
        audioTrack.add(RealtimeMicTap.shared)
        connection.add(audioTrack, streamIds: ["local_stream"])

        guard let dataChannel = connection.dataChannel(forLabel: "oai-events",
                                                       configuration: LKRTCDataChannelConfiguration()) else {
            connection.close()
            throw ConnectionError.failedToCreateDataChannel
        }
        return RealtimeConnection(connection: connection, audioTrack: audioTrack, dataChannel: dataChannel)
    }
}

nonisolated extension RealtimeConnection: LKRTCPeerConnectionDelegate {
    func peerConnectionShouldNegotiate(_: LKRTCPeerConnection) {}
    func peerConnection(_: LKRTCPeerConnection, didAdd _: LKRTCMediaStream) {}
    func peerConnection(_: LKRTCPeerConnection, didOpen _: LKRTCDataChannel) {}
    func peerConnection(_: LKRTCPeerConnection, didRemove _: LKRTCMediaStream) {}
    func peerConnection(_: LKRTCPeerConnection, didChange _: LKRTCSignalingState) {}
    func peerConnection(_: LKRTCPeerConnection, didGenerate _: LKRTCIceCandidate) {}
    func peerConnection(_: LKRTCPeerConnection, didRemove _: [LKRTCIceCandidate]) {}
    func peerConnection(_: LKRTCPeerConnection, didChange _: LKRTCIceGatheringState) {}

    func peerConnection(_: LKRTCPeerConnection, didChange newState: LKRTCIceConnectionState) {
        if newState == .failed || newState == .closed { setState(.disconnected) }
    }
}

nonisolated extension RealtimeConnection: LKRTCDataChannelDelegate {
    func dataChannel(_: LKRTCDataChannel, didReceiveMessageWith buffer: LKRTCDataBuffer) {
        if let event = decode(buffer.data) { continuation.yield(event) }
    }

    func dataChannelDidChangeState(_ dataChannel: LKRTCDataChannel) {
        switch dataChannel.readyState {
        case .open: setState(.connected)
        case .closing, .closed: setState(.disconnected)
        default: break
        }
    }
}

/// The user's microphone audio as WebRTC sends it to OpenAI (after echo cancellation and
/// noise suppression), for recording the user's side of an AI debate. A second capture
/// of the mic (e.g. `AVCaptureSession`) gets silence on iPhone while WebRTC's voice
/// processing owns it, so the recording has to come from here.
nonisolated final class RealtimeMicTap: NSObject, LKRTCAudioCustomProcessingDelegate, LKRTCAudioRenderer,
                                        @unchecked Sendable {
    /// Mono 16-bit samples and their sample rate, in 10 ms chunks on WebRTC's audio thread.
    typealias Handler = (_ samples: [Int16], _ sampleRate: Double) -> Void

    static let shared = RealtimeMicTap()

    private let lock = NSLock()
    private var _handler: Handler?
    private var sampleRate: Double = 48_000

    /// Set while recording; nil drops the audio.
    var handler: Handler? {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue; loggedAudio = false; feeder = nil } }
    }
    private var loggedAudio = false

    /// Which path delivers the recording's audio. Whichever of the processing tap and the
    /// track renderer delivers first is used for the rest of the session, so the
    /// recording never gets the same audio twice.
    private enum Feeder { case processing, renderer }
    private var feeder: Feeder?

    /// The handler, if `source` is (or now becomes) the path feeding the recording.
    private func handler(for source: Feeder) -> Handler? {
        lock.withLock {
            guard let handler = _handler else { return nil }
            if feeder == nil {
                feeder = source
                RealtimeConnection.log.debug("Recording mic audio from the \(source == .processing ? "processing tap" : "track renderer", privacy: .public)")
            }
            return feeder == source ? handler : nil
        }
    }

    func audioProcessingInitialize(sampleRate sampleRateHz: Int, channels: Int) {
        RealtimeConnection.log.debug("Mic tap initialized: \(sampleRateHz) Hz, \(channels) ch")
        lock.withLock { sampleRate = Double(sampleRateHz) }
    }

    func audioProcessingProcess(audioBuffer: LKRTCAudioBuffer) {
        guard audioBuffer.channels > 0, audioBuffer.frames > 0,
              let handler = handler(for: .processing) else { return }
        let (rate, first) = lock.withLock {
            defer { loggedAudio = true }
            return (sampleRate, !loggedAudio)
        }
        if first {
            RealtimeConnection.log.debug("Mic tap: \(audioBuffer.frames) frames x \(audioBuffer.channels) ch at \(rate) Hz")
        }

        // WebRTC keeps audio as floats on the 16-bit scale (-32768...32767).
        let source = audioBuffer.rawBuffer(forChannel: 0)
        let samples = (0..<audioBuffer.frames).map { i -> Int16 in
            let value = source[i]
            guard value.isFinite else { return 0 }
            return Int16(max(min(value, 32_767), -32_768))
        }
        handler(samples, rate)
    }

    func audioProcessingRelease() {}

    private var loggedRenderer = false

    /// The local mic track's audio, as rendered to this track sink.
    func render(pcmBuffer: AVAudioPCMBuffer) {
        let first = lock.withLock { () -> Bool in
            defer { loggedRenderer = true }
            return !loggedRenderer
        }
        let format = pcmBuffer.format
        if first {
            RealtimeConnection.log.debug("Track renderer: \(pcmBuffer.frameLength) frames, \(format.channelCount) ch, \(format.sampleRate) Hz, format \(format.commonFormat.rawValue), interleaved \(format.isInterleaved)")
        }
        let frames = Int(pcmBuffer.frameLength)
        guard frames > 0, format.channelCount > 0, let handler = handler(for: .renderer) else { return }

        // First channel only; interleaved buffers step over the other channels.
        let stride = format.isInterleaved ? Int(format.channelCount) : 1
        let samples: [Int16]
        if let data = pcmBuffer.int16ChannelData {
            samples = (0..<frames).map { data[0][$0 * stride] }
        } else if let data = pcmBuffer.floatChannelData {
            samples = (0..<frames).map { i -> Int16 in
                let value = data[0][i * stride]
                guard value.isFinite else { return 0 }
                return Int16(max(min(value * 32_767, 32_767), -32_768))
            }
        } else {
            return
        }
        handler(samples, format.sampleRate)
    }
}
