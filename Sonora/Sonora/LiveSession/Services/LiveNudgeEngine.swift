//
//  LiveNudgeEngine.swift
//  Sonora
//
//  Lightweight live coaching nudges during a session:
//    1. Eye contact  - face turned away while it's your turn to speak
//    2. Posture      - head tilted, leaning into the camera, or sinking in the frame
//    3. Wrap up      - interviewee has talked non-stop for too long
//
//  Frames come from Agora (AgoraManager forwards them), so we never open a second
//  camera. We sample ~1 frame / 2s and run ONE Vision face request on it.
//  Independent of the post-session analysis code.
//

import SwiftUI
import Vision
import CoreVideo
import ImageIO

// MARK: - Nudge types

nonisolated enum LiveNudge: String, Sendable {
    case eyeContact, posture, wrapUp

    var message: String {
        switch self {
        case .eyeContact: return "Look toward the camera"
        case .posture:    return "Sit up and keep your head level"
        case .wrapUp:     return "Start wrapping up your answer"
        }
    }

    var icon: String {
        switch self {
        case .eyeContact: return "eye"
        case .posture:    return "figure.stand"
        case .wrapUp:     return "clock"
        }
    }
}

// MARK: - Tuning (change these while testing)

nonisolated private enum Tuning {
    static let debug = true                          // console logging

    static let sampleInterval: TimeInterval = 2      // seconds between analyzed frames
    static let windowSize = 5                        // samples considered (~10s)
    static let badInWindow = 4                       // how many must be bad to nudge

    // Eye contact
    static let maxYaw = 25.0                         // degrees
    static let maxPitch = 25.0

    // Posture (all from the face)
    static let maxHeadRoll = 12.0                    // degrees of head tilt
    static let maxFaceGrowth = 1.25                  // face box 25% bigger than baseline = leaning in
    static let maxFaceDrop = 0.12                    // face center sank by 12% of frame height
    static let baselineSamples = 5                   // frames used to learn "sitting normally"

    // Long answer
    static let longAnswerSeconds: TimeInterval = 90
    static let speakingVolume = 12                   // Agora volume 0...255
    static let pauseSeconds: TimeInterval = 3        // silence this long resets the streak

    static let sameNudgeCooldown: TimeInterval = 30
    static let anyNudgeGap: TimeInterval = 10
}

// MARK: - Engine

nonisolated final class LiveNudgeEngine: @unchecked Sendable {

    private struct Reading {
        var yaw: Double?
        var pitch: Double?
        var roll: Double?
        var faceHeight: Double?    // face box height, fraction of frame height
        var faceCenterY: Double?   // 0 = bottom, 1 = top
    }

    private let queue = DispatchQueue(label: "sonora.nudges", qos: .utility)

    // Touched from Agora's capture thread (guarded by lock).
    private let lock = NSLock()
    private var lastFrameAt: TimeInterval = 0
    private var busy = false
    private var framesSeen = 0
    private var missingBufferCount = 0

    // Everything below is only touched on `queue`.
    private var handler: (@Sendable (LiveNudge) -> Void)?
    private var active = false
    private var isMyFloor = false
    private var checkLongAnswer = false

    private var gazeWindow: [Bool] = []
    private var postureWindow: [Bool] = []
    private var baselineValues: [(height: Double, centerY: Double)] = []
    private var faceBaseline: (height: Double, centerY: Double)?

    private var speakingSince: TimeInterval?
    private var lastVoiceAt: TimeInterval = 0
    private var volumeCalls = 0

    private var lastFiredAt: [LiveNudge: TimeInterval] = [:]
    private var lastAnyFiredAt: TimeInterval = -1000

    private func log(_ message: String) {
        if Tuning.debug { print("🧭 Nudge:", message) }
    }

    private func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Public API

    func setHandler(_ newHandler: (@Sendable (LiveNudge) -> Void)?) {
        queue.async {
            self.handler = newHandler
            self.log("handler \(newHandler == nil ? "cleared" : "set")")
        }
    }

    /// Call whenever the partner joins/leaves, or the turn changes.
    func setContext(active: Bool, isMyFloor: Bool, checkLongAnswer: Bool) {
        queue.async {
            if self.isMyFloor != isMyFloor {
                self.speakingSince = nil
                self.gazeWindow.removeAll()
            }
            self.active = active
            self.isMyFloor = isMyFloor
            self.checkLongAnswer = checkLongAnswer
            self.log("context active=\(active) myFloor=\(isMyFloor) longAnswerCheck=\(checkLongAnswer)")
        }
    }

    func reset() {
        queue.async {
            self.handler = nil
            self.active = false
            self.gazeWindow.removeAll()
            self.postureWindow.removeAll()
            self.baselineValues.removeAll()
            self.faceBaseline = nil
            self.speakingSince = nil
            self.lastFiredAt.removeAll()
            self.lastAnyFiredAt = -1000
        }
    }

    /// Called on Agora's capture thread for every local frame. Cheap: it throttles
    /// and hops to a background queue before doing any Vision work.
    func process(pixelBuffer: CVPixelBuffer, rotation: Int32) {
        let t = now()
        lock.lock()
        framesSeen += 1
        let seen = framesSeen
        let skip = busy || (t - lastFrameAt) < Tuning.sampleInterval
        if !skip { busy = true; lastFrameAt = t }
        lock.unlock()

        if seen == 1 {
            log("first frame received \(CVPixelBufferGetWidth(pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer)) rotation=\(rotation)")
        } else if seen % 300 == 0 {
            log("\(seen) frames received so far")
        }
        guard !skip else { return }

        nonisolated(unsafe) let buffer = pixelBuffer
        queue.async {
            defer { self.lock.lock(); self.busy = false; self.lock.unlock() }
            guard self.active else {
                self.log("frame skipped: not active (partner not here yet, or session ending)")
                return
            }
            self.evaluate(self.analyze(buffer, rotation: rotation))
        }
    }

    /// Agora called onCapture but gave us no CVPixelBuffer (wrong format preference?).
    func missingBuffer() {
        lock.lock()
        missingBufferCount += 1
        let n = missingBufferCount
        lock.unlock()
        if n == 1 || n % 300 == 0 {
            log("onCapture fired but pixelBuffer was nil (\(n) times). Check getVideoFormatPreference.")
        }
    }

    /// Called from Agora's volume indication (local user, ~every 500ms).
    func localVolume(_ volume: Int) {
        let t = now()
        queue.async {
            self.volumeCalls += 1
            if self.volumeCalls == 1 { self.log("first volume callback received (volume \(volume))") }
            guard self.active, self.isMyFloor, self.checkLongAnswer else {
                self.speakingSince = nil
                return
            }
            if self.volumeCalls % 10 == 0 {
                let streak = self.speakingSince.map { Int(t - $0) } ?? 0
                self.log("volume=\(volume) speaking streak=\(streak)s")
            }
            if volume > Tuning.speakingVolume {
                self.lastVoiceAt = t
                if self.speakingSince == nil { self.speakingSince = t }
            } else if self.speakingSince != nil, t - self.lastVoiceAt > Tuning.pauseSeconds {
                self.speakingSince = nil
            }
            if let start = self.speakingSince, t - start > Tuning.longAnswerSeconds {
                self.speakingSince = t   // restart the streak so it can fire again later
                self.fire(.wrapUp)
            }
        }
    }

    // MARK: Vision

    private func analyze(_ buffer: CVPixelBuffer, rotation: Int32) -> Reading {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        let visionHandler = VNImageRequestHandler(
            cvPixelBuffer: buffer,
            orientation: Self.orientation(for: rotation),
            options: [:])
        try? visionHandler.perform([request])

        var reading = Reading()
        // Use the biggest face in frame (that's the person on camera).
        guard let face = request.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height }) else {
            return reading
        }
        reading.faceHeight = Double(face.boundingBox.height)
        reading.faceCenterY = Double(face.boundingBox.midY)
        if let yaw = face.yaw, let pitch = face.pitch {
            reading.yaw = yaw.doubleValue * 180 / .pi
            reading.pitch = pitch.doubleValue * 180 / .pi
        }
        if let roll = face.roll {
            reading.roll = roll.doubleValue * 180 / .pi
        }
        return reading
    }

    /// Agora's `rotation` = degrees clockwise to make the frame upright.
    private static func orientation(for rotation: Int32) -> CGImagePropertyOrientation {
        switch rotation {
        case 90:  return .right
        case 180: return .down
        case 270: return .left
        default:  return .up
        }
    }

    // MARK: Decisions

    private func evaluate(_ r: Reading) {
        func f(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "nil" }
        log("reading yaw=\(f(r.yaw)) pitch=\(f(r.pitch)) roll=\(f(r.roll)) faceH=\(f(r.faceHeight)) faceY=\(f(r.faceCenterY)) baselineH=\(f(faceBaseline?.height)) myFloor=\(isMyFloor) gaze=\(gazeWindow.count) posture=\(postureWindow.count)")
        guard let yaw = r.yaw, let pitch = r.pitch,
              let roll = r.roll, let height = r.faceHeight, let centerY = r.faceCenterY else {
            log("no face found in this frame")
            return
        }

        // 1. Eye contact (only while it's my turn to speak)
        if isMyFloor {
            let bad = abs(yaw) > Tuning.maxYaw || abs(pitch) > Tuning.maxPitch
            Self.push(bad, into: &gazeWindow)
            if Self.isBad(gazeWindow), fire(.eyeContact) { gazeWindow.removeAll() }
        }

        // 2. Posture
        if let base = faceBaseline {
            let bad = abs(roll) > Tuning.maxHeadRoll
                || height > base.height * Tuning.maxFaceGrowth
                || centerY < base.centerY - Tuning.maxFaceDrop
            Self.push(bad, into: &postureWindow)
            if Self.isBad(postureWindow), fire(.posture) { postureWindow.removeAll() }
        } else if abs(roll) < Tuning.maxHeadRoll, abs(yaw) < Tuning.maxYaw {
            // Learn what "sitting normally" looks like from the first few good frames.
            baselineValues.append((height, centerY))
            if baselineValues.count >= Tuning.baselineSamples {
                let b = (height: Self.median(baselineValues.map { $0.height }),
                         centerY: Self.median(baselineValues.map { $0.centerY }))
                faceBaseline = b
                log("posture baseline set: faceH=\(f(b.height)) faceY=\(f(b.centerY))")
            }
        }
    }

    private static func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }

    private static func push(_ value: Bool, into window: inout [Bool]) {
        window.append(value)
        if window.count > Tuning.windowSize { window.removeFirst() }
    }

    private static func isBad(_ window: [Bool]) -> Bool {
        window.count == Tuning.windowSize && window.filter { $0 }.count >= Tuning.badInWindow
    }

    /// Returns true only if the nudge was actually sent (not held back by a cooldown).
    @discardableResult
    private func fire(_ nudge: LiveNudge) -> Bool {
        let t = now()
        guard t - lastAnyFiredAt >= Tuning.anyNudgeGap,
              t - (lastFiredAt[nudge] ?? -1000) >= Tuning.sameNudgeCooldown else {
            log("\(nudge.rawValue) suppressed by cooldown")
            return false
        }
        lastAnyFiredAt = t
        lastFiredAt[nudge] = t
        log("FIRING \(nudge.rawValue) (handler \(handler == nil ? "is NIL" : "present"))")
        handler?(nudge)
        return true
    }
}

// MARK: - UI

struct NudgeBanner: View {
    let nudge: LiveNudge

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: nudge.icon).font(.title3.weight(.bold))
            Text(nudge.message).font(.headline)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(red: 80 / 255, green: 78 / 255, blue: 118 / 255), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.9), lineWidth: 2))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .padding(.top, 12)
    }
}
