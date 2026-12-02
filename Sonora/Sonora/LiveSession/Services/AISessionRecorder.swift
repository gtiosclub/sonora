//
//  AISessionRecorder.swift
//  Sonora
//
//  Records the user's side of an AI session (front camera + microphone) to an .mp4
//  for the analysis pipeline. Falls back to audio only when there's no camera
//  (e.g. the simulator). Two ways to keep the AI out of the recording:
//
//  - Realtime sessions (interview, audience): the voice should come from
//    `RealtimeMicTap`, the mic audio WebRTC sends to OpenAI. If that delivers nothing
//    in the first 1.5 s (it didn't on a test iPhone, so nothing got recorded), the
//    recording falls back to this capture session's own microphone for the session.
//    While the AI talks the audio is written as silence (`silenced`).
//  - Turn-based debate: the voice comes from this capture session's microphone, and
//    recording is `paused` whenever it isn't the user's turn. Paused time is cut out
//    of the file entirely, so the clip holds only the user's turns, back to back.
//    Each stretch between `resumeUser()` and `pauseUser()` is also saved as its own
//    audio file, so that turn can be transcribed for the AI's reply.
//

import AVFoundation
import OSLog

nonisolated final class AISessionRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                          AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let log = Logger(subsystem: "Sonora", category: "Recorder")
    private let queue = DispatchQueue(label: "sonora.aidebate.recorder")
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()

    /// Where the recorded voice comes from.
    enum AudioSource: String { case microphone, webRTC }

    // Only touched on `queue`.
    private var isConfigured = false
    private var isRecording = false
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var audioFormat: CMAudioFormatDescription?
    private var audioSampleRate: Double = 0
    private var audioStart: CMTime?          // when the first audio sample was captured
    private var audioSamplesWritten: Int64 = 0
    private var fileURL: URL?
    private var audioSource: AudioSource?
    private var loudestSample: Int16 = 0     // of the unsilenced audio, to spot a silent mic
    private var pausedAt: CMTime?            // when the current pause began (capture clock)
    private var pausedTotal: CMTime = .zero  // all paused time so far, cut out of the video
    private var segmentFile: AVAudioFile?    // the current user turn, for transcription
    private var segmentURL: URL?
    private var recordingStartedAt: CMTime?  // to give the call's audio a moment to arrive
    private var deliveringSource: AudioSource?  // the source actually written, once chosen

    private let lock = NSLock()
    private var _silenced = false
    private var _paused = false
    private var _cameraOff = false
    private var _hasCamera = false

    /// True while the AI is speaking: audio is written as silence.
    var silenced: Bool {
        get { lock.withLock { _silenced } }
        set { lock.withLock { _silenced = newValue } }
    }

    /// True while it isn't the user's turn (turn-based debate): nothing is written.
    var paused: Bool { lock.withLock { _paused } }

    var hasCamera: Bool { lock.withLock { _hasCamera } }

    /// True while the user has turned their camera off: video frames are skipped.
    var cameraOff: Bool {
        get { lock.withLock { _cameraOff } }
        set { lock.withLock { _cameraOff = newValue } }
    }

    /// Asks for access, sets up the camera (if any), and starts the preview.
    /// `source` picks where the voice comes from (see the top of the file).
    func prepare(source: AudioSource) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DrillRecorderError.microphoneDenied }
        let cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.configureIfNeeded(cameraAllowed: cameraAllowed, source: source)
                if !self.session.isRunning { self.session.startRunning() }
                continuation.resume()
            }
        }
    }

    private func configureIfNeeded(cameraAllowed: Bool, source: AudioSource) {
        guard !isConfigured else { return }
        isConfigured = true

        // The app sets up the audio session (WebRTC for realtime sessions, the debate
        // model for turn-based ones), so capture must not change it.
        session.automaticallyConfiguresApplicationAudioSession = false
        session.usesApplicationAudioSession = true

        // Realtime sessions get the mic too, as a fallback (see the top of the file).
        addMicrophone()

        guard cameraAllowed,
              let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let cameraInput = try? AVCaptureDeviceInput(device: camera)
        else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Small video keeps a full debate under the storage upload limit.
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }

        guard session.canAddInput(cameraInput), session.canAddOutput(videoOutput) else { return }
        session.addInput(cameraInput)
        session.addOutput(videoOutput)
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported { connection.isVideoMirrored = true }
        }
        lock.withLock { _hasCamera = true }
    }

    /// The microphone, for the user's voice in a turn-based debate.
    private func addMicrophone() {
        guard let microphone = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: microphone)
        else { log.error("No microphone input for the recording"); return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(audioOutput) else {
            log.error("Couldn't add the microphone to the recording")
            return
        }
        session.addInput(input)
        session.addOutput(audioOutput)
        audioOutput.setSampleBufferDelegate(self, queue: queue)
    }

    /// Starts writing. For a realtime session call it once the AI call is connected,
    /// since the audio comes from it. `paused` starts it paused (turn-based debate).
    func startRecording(source: AudioSource, paused: Bool = false) {
        lock.withLock { _paused = paused }
        queue.async {
            self.fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ai-session-\(UUID().uuidString).mp4")
            self.audioSource = source
            self.pausedAt = paused ? self.now() : nil
            self.recordingStartedAt = self.now()
            self.isRecording = true
        }
        guard source == .webRTC else { return }
        RealtimeMicTap.shared.handler = { [weak self] samples, sampleRate in
            guard let self else { return }
            let capturedAt = self.now()
            self.queue.async {
                self.appendAudio(samples, sampleRate: sampleRate, capturedAt: capturedAt, from: .webRTC)
            }
        }
    }

    /// Turn-based debate: the user's turn starts. Recording picks up where it left off
    /// and a new audio file starts for this turn.
    func resumeUser() {
        lock.withLock { _paused = false }
        queue.async {
            if let pausedAt = self.pausedAt {
                // Before the file starts, nothing needs cutting: it starts at the first audio.
                if self.audioStart != nil {
                    self.pausedTotal = CMTimeAdd(self.pausedTotal, CMTimeSubtract(self.now(), pausedAt))
                }
                self.pausedAt = nil
            }
            self.segmentFile = nil
            self.segmentURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("turn-\(UUID().uuidString).caf")
        }
    }

    /// Turn-based debate: the user's turn is over. Recording pauses right away, and
    /// `done` gets the audio of just this turn (nil if nothing was captured), on the
    /// recorder's queue. The caller deletes the file.
    func pauseUser(_ done: @escaping @Sendable (URL?) -> Void) {
        lock.withLock { _paused = true }
        queue.async {
            if self.pausedAt == nil { self.pausedAt = self.now() }
            let url = self.segmentFile == nil ? nil : self.segmentURL
            self.segmentFile = nil   // closes the file
            self.segmentURL = nil
            done(url)
        }
    }

    /// Finishes the file and returns it, or nil if nothing was captured.
    func stopRecording() async -> URL? {
        RealtimeMicTap.shared.handler = nil
        return await withCheckedContinuation { continuation in
            queue.async {
                self.isRecording = false
                self.segmentFile = nil
                guard let writer = self.writer, writer.status == .writing else {
                    self.log.error("Nothing to save: writer \(self.writer == nil ? "never started" : "failed: \(String(describing: self.writer?.error))", privacy: .public), \(self.audioSamplesWritten) samples seen")
                    self.reset()
                    continuation.resume(returning: nil)
                    return
                }
                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()
                let seconds = self.audioSampleRate > 0 ? Double(self.audioSamplesWritten) / self.audioSampleRate : 0
                self.log.debug("Recorded \(Int(seconds)) s of audio from \(self.deliveringSource?.rawValue ?? "nothing", privacy: .public); loudest sample \(self.loudestSample) of 32767")
                let url = self.fileURL
                writer.finishWriting {
                    let ok = writer.status == .completed
                    self.log.debug("Recording finished: \(ok ? "ok" : String(describing: writer.error), privacy: .public)")
                    self.queue.async { self.reset() }
                    continuation.resume(returning: ok ? url : nil)
                }
            }
        }
    }

    /// Stops the preview (and drops any unfinished recording) when leaving the screen.
    func shutDown() {
        RealtimeMicTap.shared.handler = nil
        queue.async {
            self.isRecording = false
            self.writer?.cancelWriting()
            self.reset()
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func reset() {
        writer = nil
        videoInput = nil
        audioInput = nil
        audioFormat = nil
        audioSampleRate = 0
        audioStart = nil
        audioSamplesWritten = 0
        audioSource = nil
        loudestSample = 0
        pausedAt = nil
        pausedTotal = .zero
        segmentFile = nil
        segmentURL = nil
        recordingStartedAt = nil
        deliveringSource = nil
    }

    /// The clock the camera frames are stamped with, so audio and video line up.
    private func now() -> CMTime {
        CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
    }

    // MARK: - Writing

    /// A chunk of mono 16-bit mic audio; `capturedAt` is when its last sample was captured.
    private func appendAudio(_ samples: [Int16], sampleRate: Double, capturedAt: CMTime,
                             from source: AudioSource) {
        guard isRecording, !samples.isEmpty, sampleRate > 0, !paused,
              accepts(source, capturedAt: capturedAt) else { return }

        // Stamp audio by sample count from the first chunk, so it stays continuous.
        if audioStart == nil {
            audioStart = CMTimeSubtract(capturedAt, CMTime(value: CMTimeValue(samples.count),
                                                           timescale: CMTimeScale(sampleRate)))
        }
        guard let audioStart else { return }
        let pts = CMTimeAdd(audioStart, CMTime(value: audioSamplesWritten, timescale: CMTimeScale(sampleRate)))
        audioSamplesWritten += Int64(samples.count)

        // This turn's own audio file (turn-based debate), for transcription. Muted audio stays out.
        if segmentURL != nil && !silenced { appendToSegment(samples, sampleRate: sampleRate) }

        // The writer starts on the first audio chunk, since it sets the audio settings.
        if writer == nil { startWriter(sampleRate: sampleRate, at: pts) }
        guard let writer, writer.status == .writing,
              let audioInput, audioInput.isReadyForMoreMediaData,
              sampleRate == audioSampleRate, let audioFormat
        else { return }

        let output: [Int16]
        if silenced {
            output = [Int16](repeating: 0, count: samples.count)
        } else {
            output = samples
            if let peak = samples.lazy.map({ $0 == .min ? .max : abs($0) }).max(), peak > loudestSample {
                loudestSample = peak
            }
        }
        if let buffer = Self.sampleBuffer(output, format: audioFormat, at: pts) {
            audioInput.append(buffer)
        }
    }

    /// Only one source is written per recording: the one asked for, or for a realtime
    /// session the mic, if the call's audio hasn't shown up 1.5 s in.
    private func accepts(_ source: AudioSource, capturedAt: CMTime) -> Bool {
        if let deliveringSource { return deliveringSource == source }
        guard let wanted = audioSource else { return false }
        if source == wanted {
            deliveringSource = source
            log.debug("Recording the voice from \(source.rawValue, privacy: .public)")
            return true
        }
        if wanted == .webRTC, source == .microphone, let start = recordingStartedAt,
           CMTimeGetSeconds(CMTimeSubtract(capturedAt, start)) > 1.5 {
            deliveringSource = .microphone
            log.error("No audio from the call after 1.5 s; recording the microphone directly")
            return true
        }
        return false
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard isRecording else { return }
        if output === audioOutput {
            guard let (samples, sampleRate) = Self.monoSamples(from: sampleBuffer) else { return }
            let end = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
                                CMSampleBufferGetDuration(sampleBuffer))
            appendAudio(samples, sampleRate: sampleRate, capturedAt: end, from: .microphone)
            return
        }
        guard let writer, writer.status == .writing, !paused,
              !cameraOff, let videoInput, videoInput.isReadyForMoreMediaData else { return }
        if pausedTotal == .zero {
            videoInput.append(sampleBuffer)
        } else if let shifted = Self.shifted(sampleBuffer, by: pausedTotal) {
            // Paused time is cut from the audio, so cut it from the video too.
            videoInput.append(shifted)
        }
    }

    /// Writes this turn's audio to its own file, for transcription.
    private func appendToSegment(_ samples: [Int16], sampleRate: Double) {
        if segmentFile == nil, let segmentURL {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ]
            segmentFile = try? AVAudioFile(forWriting: segmentURL, settings: settings,
                                           commonFormat: .pcmFormatInt16, interleaved: true)
        }
        guard let segmentFile,
              let buffer = AVAudioPCMBuffer(pcmFormat: segmentFile.processingFormat,
                                            frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData?[0]
        else { return }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try? segmentFile.write(from: buffer)
    }

    /// A copy of a video frame stamped `offset` earlier.
    private static func shifted(_ buffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(buffer, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        timing.presentationTimeStamp = CMTimeSubtract(timing.presentationTimeStamp, offset)
        if timing.decodeTimeStamp.isValid {
            timing.decodeTimeStamp = CMTimeSubtract(timing.decodeTimeStamp, offset)
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: buffer,
                                              sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                              sampleBufferOut: &copy)
        return copy
    }

    private func startWriter(sampleRate: Double, at start: CMTime) {
        guard let fileURL,
              let format = Self.audioFormat(sampleRate: sampleRate),
              let writer = try? AVAssetWriter(outputURL: fileURL, fileType: .mp4)
        else { log.error("Couldn't create the writer at \(sampleRate) Hz"); return }

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        audioInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(audioInput) else { log.error("Writer rejected the audio input at \(sampleRate) Hz"); return }
        writer.add(audioInput)

        if hasCamera {
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 480,
                AVVideoHeightKey: 640,
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 250_000,
                    AVVideoMaxKeyFrameIntervalKey: 60,
                ],
            ])
            videoInput.expectsMediaDataInRealTime = true
            if writer.canAdd(videoInput) {
                writer.add(videoInput)
                self.videoInput = videoInput
            }
        }

        guard writer.startWriting() else {
            log.error("Writer didn't start: \(String(describing: writer.error), privacy: .public)")
            return
        }
        log.debug("Recording audio at \(sampleRate) Hz from \(self.audioSource?.rawValue ?? "?", privacy: .public)")
        writer.startSession(atSourceTime: start)
        self.writer = writer
        self.audioInput = audioInput
        self.audioFormat = format
        self.audioSampleRate = sampleRate
    }

    /// The first channel of a captured audio buffer as 16-bit samples, with its rate.
    private static func monoSamples(from sampleBuffer: CMSampleBuffer) -> ([Int16], Double)? {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate > 0
        else { return nil }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return nil }

        var list = AudioBufferList()
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: &list,
            bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block
        ) == noErr, let data = list.mBuffers.mData else { return nil }

        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let interleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let stride = interleaved ? max(Int(asbd.mChannelsPerFrame), 1) : 1
        let available = Int(list.mBuffers.mDataByteSize) / Int(max(asbd.mBitsPerChannel / 8, 1)) / stride
        let count = min(frames, available)
        guard count > 0 else { return nil }

        let samples: [Int16]
        switch (isFloat, asbd.mBitsPerChannel) {
        case (true, 32):
            let source = data.assumingMemoryBound(to: Float.self)
            samples = (0..<count).map { i -> Int16 in
                let value = source[i * stride]
                guard value.isFinite else { return 0 }
                return Int16(max(min(value * 32_767, 32_767), -32_768))
            }
        case (false, 16):
            let source = data.assumingMemoryBound(to: Int16.self)
            samples = (0..<count).map { source[$0 * stride] }
        case (false, 32):
            let source = data.assumingMemoryBound(to: Int32.self)
            samples = (0..<count).map { Int16(truncatingIfNeeded: source[$0 * stride] >> 16) }
        default:
            return nil
        }
        return (samples, asbd.mSampleRate)
    }

    private static func audioFormat(sampleRate: Double) -> CMAudioFormatDescription? {
        var description = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description,
                                       layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        return format
    }

    private static func sampleBuffer(_ samples: [Int16], format: CMAudioFormatDescription,
                                     at pts: CMTime) -> CMSampleBuffer? {
        let byteCount = samples.count * MemoryLayout<Int16>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == kCMBlockBufferNoErr, let block else { return nil }

        let copied = samples.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }

        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: samples.count, presentationTimeStamp: pts,
            packetDescriptions: nil, sampleBufferOut: &buffer
        )
        return buffer
    }
}
