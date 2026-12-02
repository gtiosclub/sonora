import AVFoundation
enum AudioExtractorError: LocalizedError {
    case unreadableMedia(String)
    case noAudioTrack
    case exportSessionUnavailable
    case exportFailed(String)
    var errorDescription: String? {
        switch self {
        case .unreadableMedia(let detail):
            return "Couldn't read this file as media: \(detail)"
        case .noAudioTrack:
            return "This file has no audio track."
        case .exportSessionUnavailable:
            return "Couldn't create an export session for this file."
        case .exportFailed(let detail):
            return "Export failed: \(detail)"
        }
    }
}
enum AudioExtractor {
    // Extracts the audio from a video and writes it to a new .m4a in the temp directory. Returns URL of new .m4a file.
    static func extractAudio(from videoURL: URL) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        // Making sure the file is readable media and actually has an audio track.
        let audioTracks: [AVAssetTrack]
        do {
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            // Example: a .json file is not media at all
            throw AudioExtractorError.unreadableMedia(error.localizedDescription)
        }
        guard !audioTracks.isEmpty else {
            throw AudioExtractorError.noAudioTrack
        }
        // Unique output path in the temp directory (export fails if the file exists).
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: outputURL)
        // Export the audio only.
        guard let session = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetAppleM4A
        ) else {
            throw AudioExtractorError.exportSessionUnavailable
        }
        do {
            if #available(iOS 18.0, macOS 15.0, *) {
                try await session.export(to: outputURL, as: .m4a)
            } else {
                session.outputURL = outputURL
                session.outputFileType = .m4a
                await session.export()
                if session.status != .completed {
                    throw session.error
                        ?? AudioExtractorError.exportFailed("status \(session.status.rawValue)")
                }
            }
        } catch let error as AudioExtractorError {
            throw error
        } catch {
            throw AudioExtractorError.exportFailed(error.localizedDescription)
        }
        return outputURL
    }
}

/// Trims a recording down to a time window, so interview/speech analysis can score only
/// the turn where the user had the floor. Best-effort: if the window covers the whole
/// clip, or trimming can't be set up, it returns the original URL unchanged so the
/// caller still has a usable recording.
enum MediaTrimmer {
    /// Returns a new temp .mp4 containing only `window` of `url` (clamped to the clip's
    /// real length). Returns `url` unchanged when there's effectively nothing to trim.
    static func trim(_ url: URL, to window: ClosedRange<TimeInterval>) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration > 0 else { return url }

        let lo = max(0, window.lowerBound)
        let hi = min(window.upperBound.isFinite ? window.upperBound : duration, duration)
        // Nothing meaningful to cut (covers the clip, or the window is degenerate).
        guard hi - lo > 0.5, lo > 0.5 || hi < duration - 0.5 else { return url }

        let range = CMTimeRange(
            start: CMTime(seconds: lo, preferredTimescale: 600),
            end: CMTime(seconds: hi, preferredTimescale: 600)
        )
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")
        try? FileManager.default.removeItem(at: outputURL)

        // Passthrough keeps the original encoding (no re-encode), and honors timeRange.
        guard let session = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            return url
        }
        session.timeRange = range

        do {
            if #available(iOS 18.0, macOS 15.0, *) {
                try await session.export(to: outputURL, as: .mp4)
            } else {
                session.outputURL = outputURL
                session.outputFileType = .mp4
                await session.export()
                guard session.status == .completed else {
                    return url
                }
            }
        } catch {
            return url
        }
        return outputURL
    }
}
