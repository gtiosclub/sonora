import Foundation

/// Runs the full video-analysis pipeline for a recorded video:
/// sample frames -> per frame detect face (gaze) and body pose -> posture.
/// This composes the video services we have today and returns the raw,
/// time-stamped readings. Turning these into rubric scores/findings is a
/// separate step (see the scoring notes alongside SpeechPipeline).
struct VideoPipeline {

    /// The phases `run` moves through, reported via `onProgress`.
    enum Step: String {
        case samplingFrames = "Sampling frames…"
        case analyzingFrames = "Analyzing frames…"
    }

    /// A face reading (yaw/pitch/roll) at one moment in the video.
    struct TimedFace {
        let time: TimeInterval
        let face: FaceSample
    }

    /// A posture reading (shoulder tilt / head height) at one moment in the video.
    struct TimedPosture {
        let time: TimeInterval
        let posture: PostureMeasurement
    }

    /// Everything the video services produced, keyed by time.
    struct Result {
        let frameCount: Int
        let duration: TimeInterval          // timestamp of the last sampled frame
        let faces: [TimedFace]              // frames where a face was found
        let poses: [BodyPoseSample]         // frames where a body pose was found
        let postures: [TimedPosture]        // poses that had enough joints for posture
    }

    /// Samples the video and runs every video service over each frame.
    /// `onProgress` is called at the start of each phase; it defaults to a no-op.
    func run(
        videoURL: URL,
        framesPerSecond: Double = 1,
        onProgress: @MainActor (Step) -> Void = { _ in }
    ) async throws -> Result {
        // 1. Pull evenly spaced frames out of the video.
        onProgress(.samplingFrames)
        let frames = try await FrameSampler().sampleFrames(from: videoURL, framesPerSecond: framesPerSecond)

        // 2. Run face + pose + posture on each frame, keeping whatever was found.
        //    Processed serially on one background thread. Vision's `perform` is a
        //    SYNCHRONOUS blocking call, so spawning one task per frame (unbounded)
        //    floods the cooperative thread pool with blocking work and deadlocks —
        //    hard to hit on short clips, reliably fatal on a multi-minute session with
        //    a second analysis running at the same time. A serial pass over downscaled
        //    frames is well under a second even for a ~2-minute clip, so there's nothing
        //    to gain from parallelizing it. Detached to keep the work off the main actor.
        onProgress(.analyzingFrames)

        let readings = await Task.detached(priority: .userInitiated) {
            frames.map(Self.analyze(frame:))
        }.value

        // Frames arrive in timeline order, so the readings already are too.
        let faces = readings.compactMap(\.face)
        let poses = readings.compactMap(\.pose)
        let postures = readings.compactMap(\.posture)

        return Result(
            frameCount: frames.count,
            duration: frames.last?.timestamp ?? 0,
            faces: faces,
            poses: poses,
            postures: postures
        )
    }

    /// What one frame produced: any face, body pose, and posture reading found in it.
    nonisolated private struct FrameReading {
        var face: TimedFace?
        var pose: BodyPoseSample?
        var posture: TimedPosture?
    }

    /// Runs face + pose + posture on a single frame. `nonisolated` so the detached
    /// serial pass runs it off the main actor.
    nonisolated private static func analyze(frame: Frame) -> FrameReading {
        var reading = FrameReading()
        if let face = try? FaceDetector().detectFace(in: frame.image) {
            reading.face = TimedFace(time: frame.timestamp, face: face)
        }
        if let pose = try? BodyPoseDetector().detectPose(in: frame) {
            reading.pose = pose
            if let posture = PostureAnalyzer().analyze(pose) {
                reading.posture = TimedPosture(time: frame.timestamp, posture: posture)
            }
        }
        return reading
    }
}
