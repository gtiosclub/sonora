//
//  RecordingMerger.swift
//  Sonora
//
//  Created by Shreeya Garg on 11/29/26.
//

import AVFoundation

enum RecordingMerger {
    struct MergeError: Error { let message: String }

    /// Side-by-side video, both audio tracks mixed. `rightOffset` = seconds the right clip started after the left.
    static func merge(left: URL, right: URL, rightOffset: TimeInterval, output: URL) async throws {
        let composition = AVMutableComposition()
        let half = CGSize(width: 640, height: 720)
        var layers: [AVMutableVideoCompositionLayerInstruction] = []
        var total = CMTime.zero

        for (index, url) in [left, right].enumerated() {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let start = index == 1 ? CMTime(seconds: rightOffset, preferredTimescale: 600) : CMTime.zero
            let range = CMTimeRange(start: .zero, duration: duration)
            total = CMTimeMaximum(total, CMTimeAdd(start, duration))

            if let src = try await asset.loadTracks(withMediaType: .video).first,
               let track = composition.addMutableTrack(withMediaType: .video,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(range, of: src, at: start)

                let natural = try await src.load(.naturalSize)
                let preferred = try await src.load(.preferredTransform)
                let oriented = natural.applying(preferred)
                let w = abs(oriented.width), h = abs(oriented.height)
                let scale = min(half.width / w, half.height / h)
                let tx = CGFloat(index) * half.width + (half.width - w * scale) / 2
                let ty = (half.height - h * scale) / 2

                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
                layer.setTransform(
                    preferred
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: tx, y: ty)),
                    at: .zero
                )
                layers.append(layer)
            }

            if let src = try await asset.loadTracks(withMediaType: .audio).first,
               let track = composition.addMutableTrack(withMediaType: .audio,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(range, of: src, at: start)
            }
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: total)
        instruction.layerInstructions = layers

        let videoComposition = AVMutableVideoComposition()
        videoComposition.instructions = [instruction]
        videoComposition.renderSize = CGSize(width: half.width * 2, height: half.height)
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)

        try? FileManager.default.removeItem(at: output)
        guard let export = AVAssetExportSession(asset: composition,
                                                presetName: AVAssetExportPresetMediumQuality) else {
            throw MergeError(message: "no export session")
        }
        export.outputURL = output
        export.outputFileType = .mp4
        export.videoComposition = videoComposition
        export.fileLengthLimit = 45_000_000      // keep under Supabase's per-file cap (I believe 50 MB on free)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously {
                continuation.resume()
            }
        }
                guard export.status == .completed else {
            throw export.error ?? MergeError(message: "export failed")
        }
    }
}
