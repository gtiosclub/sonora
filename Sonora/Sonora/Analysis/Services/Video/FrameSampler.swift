//
//  FrameSampler.swift
//  Sonora
//
//  Created by Dev Patel on 9/28/26.
//

import AVFoundation
import UIKit

/// One frame from the video, and when it appears (in seconds).
struct Frame {
    let image: UIImage
    let timestamp: Double
}

struct FrameSampler {

    /// Grabs frames from a video at a steady rate.
    /// Example: framesPerSecond = 1 returns one frame at 0s, 1s, 2s, ...
    ///
    /// `maxFrames` caps the total sampled frames: on a long recording the interval is
    /// stretched so we never decode (or run Vision over) more than this many frames.
    /// Gaze/posture are statistical trends, so ~1 sample every couple of seconds is
    /// plenty, and this keeps a 10-minute clip from costing 10× a 1-minute one.
    func sampleFrames(from videoURL: URL, framesPerSecond: Double = 1, maxFrames: Int = 120) async throws -> [Frame] {
        let asset = AVURLAsset(url: videoURL)
        let videoLength = try await asset.load(.duration).seconds

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true       // keeps the video upright
        // Allow snapping to a nearby decoded frame instead of decoding each exact frame.
        // Exact (.zero) extraction forces a decode from the nearest keyframe every time,
        // which is dramatically slower; gaze/posture trends don't need frame-exact times.
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        // Downscale large (often 4K) frames: Vision face/pose don't need full resolution,
        // and smaller images both decode and analyze much faster. Aspect ratio is kept.
        generator.maximumSize = CGSize(width: 1280, height: 1280)

        // Widen the interval when the requested rate would exceed `maxFrames`, so a long
        // recording is sampled more sparsely rather than producing hundreds of frames.
        let requestedInterval = 1.0 / framesPerSecond
        let cappedInterval = videoLength > 0 ? videoLength / Double(maxFrames) : requestedInterval
        let secondsBetweenFrames = max(requestedInterval, cappedInterval)
        var times: [CMTime] = []
        var timestamp = 0.0
        while timestamp < videoLength {
            times.append(CMTime(seconds: timestamp, preferredTimescale: 600))
            timestamp += secondsBetweenFrames
        }

        // Batch generation streams frames in one efficient forward pass over the video,
        // rather than seeking per frame. Tag each with the time we asked for so spacing
        // stays uniform for the downstream trend analysis.
        var frames: [Frame] = []
        for await result in generator.images(for: times) {
            if case .success(let requestedTime, let image, _) = result {
                frames.append(Frame(image: UIImage(cgImage: image), timestamp: requestedTime.seconds))
            }
        }
        return frames.sorted { $0.timestamp < $1.timestamp }
    }
}

extension FrameSampler {
    func quickTest() async {
        let videoURL = Bundle.main.url(forResource: "sample_video", withExtension: "mov")!
        let frames = try? await sampleFrames(from: videoURL)
        print("Got \(frames?.count ?? 0) frames")
        frames?.forEach { print($0.timestamp) }
    }
}
