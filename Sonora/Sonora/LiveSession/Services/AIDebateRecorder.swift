//
//  AIDebateRecorder.swift
//  Sonora
//
//  Records the user's side of an AI debate (front camera + microphone) to an .mp4
//  for the analysis pipeline. While the AI is talking, the recorded audio is
//  silenced so its voice coming out of the speaker isn't scored as the user's.
//  Falls back to audio only when there's no camera (e.g. the simulator).
//

import AVFoundation

nonisolated final class AIDebateRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                          AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "sonora.aidebate.recorder")
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()

    // Only touched on `queue`.
    private var isConfigured = false
    private var isRecording = false
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var fileURL: URL?

    private let lock = NSLock()
    private var _silenced = false
    private var _cameraOff = false
    private var _hasCamera = false

    /// True while the AI is speaking: audio is written as silence.
    var silenced: Bool {
        get { lock.withLock { _silenced } }
        set { lock.withLock { _silenced = newValue } }
    }

    var hasCamera: Bool { lock.withLock { _hasCamera } }

    /// True while the user has turned their camera off: video frames are skipped.
    var cameraOff: Bool {
        get { lock.withLock { _cameraOff } }
        set { lock.withLock { _cameraOff = newValue } }
    }

    /// Asks for access, sets up the camera (if any) and microphone, and starts the preview.
    func prepare() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DrillRecorderError.microphoneDenied }
        let cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configureIfNeeded(cameraAllowed: cameraAllowed)
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureIfNeeded(cameraAllowed: Bool) throws {
        guard !isConfigured else { return }
        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            throw DrillRecorderError.couldNotStart("no microphone")
        }

        // WebRTC owns the audio session (playAndRecord / videoChat) for the AI's voice.
        session.automaticallyConfiguresApplicationAudioSession = false
        session.usesApplicationAudioSession = true

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Small video keeps a full debate under the storage upload limit.
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }

        do {
            let microphoneInput = try AVCaptureDeviceInput(device: microphone)
            guard session.canAddInput(microphoneInput), session.canAddOutput(audioOutput) else {
                throw DrillRecorderError.couldNotStart("the microphone is busy")
            }
            session.addInput(microphoneInput)
            session.addOutput(audioOutput)
            audioOutput.setSampleBufferDelegate(self, queue: queue)

            if cameraAllowed,
               let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
               let cameraInput = try? AVCaptureDeviceInput(device: camera),
               session.canAddInput(cameraInput), session.canAddOutput(videoOutput) {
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
        } catch let error as DrillRecorderError {
            throw error
        } catch {
            throw DrillRecorderError.couldNotStart(error.localizedDescription)
        }
        isConfigured = true
    }

    func startRecording() {
        queue.async {
            self.fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ai-debate-\(UUID().uuidString).mp4")
            self.isRecording = true
        }
    }

    /// Finishes the file and returns it, or nil if nothing was captured.
    func stopRecording() async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.isRecording = false
                guard let writer = self.writer, writer.status == .writing else {
                    self.reset()
                    continuation.resume(returning: nil)
                    return
                }
                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()
                let url = self.fileURL
                writer.finishWriting {
                    let ok = writer.status == .completed
                    self.queue.async { self.reset() }
                    continuation.resume(returning: ok ? url : nil)
                }
            }
        }
    }

    /// Stops the preview (and drops any unfinished recording) when leaving the screen.
    func shutDown() {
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
    }

    // MARK: - Writing

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard isRecording else { return }
        let isAudio = output === audioOutput

        // The writer starts on the first audio buffer, since its format sets the audio settings.
        if writer == nil {
            guard isAudio else { return }
            startWriter(with: sampleBuffer)
        }
        guard let writer, writer.status == .writing else { return }

        if isAudio {
            guard let audioInput, audioInput.isReadyForMoreMediaData else { return }
            if silenced { Self.zeroAudio(in: sampleBuffer) }
            audioInput.append(sampleBuffer)
        } else {
            guard !cameraOff, let videoInput, videoInput.isReadyForMoreMediaData else { return }
            videoInput.append(sampleBuffer)
        }
    }

    private func startWriter(with audioBuffer: CMSampleBuffer) {
        guard let fileURL,
              let format = CMSampleBufferGetFormatDescription(audioBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              let writer = try? AVAssetWriter(outputURL: fileURL, fileType: .mp4)
        else { return }

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: asbd.mSampleRate,
            AVNumberOfChannelsKey: min(Int(asbd.mChannelsPerFrame), 2),
            AVEncoderBitRateKey: 64_000,
        ])
        audioInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(audioInput) else { return }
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

        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(audioBuffer))
        self.writer = writer
        self.audioInput = audioInput
    }

    private static func zeroAudio(in sampleBuffer: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0,
                                   dataLength: CMBlockBufferGetDataLength(block))
    }
}
