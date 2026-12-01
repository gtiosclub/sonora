//
//  DrillRecorder.swift
//  Sonora
//
//  Records a drill response: the microphone for an audio drill, the front camera
//  plus microphone for a video drill. Produces a file the analysis pipeline reads.
//

import AVFoundation
import UIKit

enum DrillRecorderError: LocalizedError {
    case microphoneDenied
    case cameraDenied
    case cameraUnavailable
    case couldNotStart(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Sonora needs microphone access to record your drill. Turn it on in Settings."
        case .cameraDenied:
            return "Sonora needs camera access for a video drill. Turn it on in Settings, or respond with audio."
        case .cameraUnavailable:
            return "No camera is available on this device. Respond with audio instead."
        case .couldNotStart(let detail):
            return "Couldn't start recording: \(detail)"
        }
    }
}

// MARK: - Audio

/// Microphone-only recording to an .m4a file.
final class DrillAudioRecorder {
    private var recorder: AVAudioRecorder?
    private(set) var fileURL: URL?

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw DrillRecorderError.microphoneDenied
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            throw DrillRecorderError.couldNotStart(error.localizedDescription)
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("drill-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw DrillRecorderError.couldNotStart("the recorder didn't start") }
            self.recorder = recorder
            fileURL = url
        } catch let error as DrillRecorderError {
            throw error
        } catch {
            throw DrillRecorderError.couldNotStart(error.localizedDescription)
        }
    }

    /// 0...1 loudness right now, for the level meter.
    var level: Double {
        guard let recorder, recorder.isRecording else { return 0 }
        recorder.updateMeters()
        let decibels = Double(recorder.averagePower(forChannel: 0))   // -160...0
        return min(max((decibels + 50) / 50, 0), 1)
    }

    /// Stops and returns the file. Nil if nothing was recording.
    func stop() -> URL? {
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return fileURL
    }

    func discard() {
        _ = stop()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
    }
}

// MARK: - Video

/// Front camera + microphone recording to a .mov file. The capture session runs on its
/// own queue; `session` is shown by `CameraPreview`.
nonisolated final class DrillCameraRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "sonora.drill.camera")
    private var isConfigured = false
    private var finished: CheckedContinuation<URL, Error>?

    /// Asks for camera and microphone access, then sets up and starts the preview.
    func prepare() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw DrillRecorderError.cameraDenied }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DrillRecorderError.microphoneDenied }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configureIfNeeded()
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureIfNeeded() throws {
        guard !isConfigured else { return }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(for: .video)
        else { throw DrillRecorderError.cameraUnavailable }
        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            throw DrillRecorderError.couldNotStart("no microphone")
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high
        do {
            let cameraInput = try AVCaptureDeviceInput(device: camera)
            let microphoneInput = try AVCaptureDeviceInput(device: microphone)
            guard session.canAddInput(cameraInput), session.canAddInput(microphoneInput),
                  session.canAddOutput(output)
            else { throw DrillRecorderError.couldNotStart("the camera is busy") }
            session.addInput(cameraInput)
            session.addInput(microphoneInput)
            session.addOutput(output)
        } catch let error as DrillRecorderError {
            throw error
        } catch {
            throw DrillRecorderError.couldNotStart(error.localizedDescription)
        }
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.isVideoMirrored = true
        }
        isConfigured = true
    }

    func startRecording() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("drill-\(UUID().uuidString).mov")
        queue.async { self.output.startRecording(to: url, recordingDelegate: self) }
    }

    /// Stops recording and returns the finished file.
    func stopRecording() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.output.isRecording else {
                    continuation.resume(throwing: DrillRecorderError.couldNotStart("nothing was recording"))
                    return
                }
                self.finished = continuation
                self.output.stopRecording()
            }
        }
    }

    /// Stops the preview (and any recording) when leaving the screen.
    func shutDown() {
        queue.async {
            if self.output.isRecording { self.output.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            guard let continuation = self.finished else { return }
            self.finished = nil
            // A "finished successfully" flag can come with an error (e.g. max length hit).
            let succeeded = (error as NSError?)?
                .userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
            if succeeded {
                continuation.resume(returning: outputFileURL)
            } else {
                continuation.resume(throwing: error ?? DrillRecorderError.couldNotStart("recording failed"))
            }
        }
    }
}
