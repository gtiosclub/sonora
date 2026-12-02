import Foundation
import OSLog

/// Runs the full speech-analysis pipeline for a recorded video:
/// extract audio -> transcribe with Deepgram -> decode -> build the report.
struct SpeechPipeline {
    private static let log = Logger(subsystem: "Sonora", category: "Speech")

    /// The phases `analyze` moves through, reported via `onProgress`.
    enum Step: String {
        case extractingAudio = "Extracting audio…"
        case transcribing = "Transcribing…"
        case analyzing = "Analyzing…"
    }

    /// The transcript plus the report built from it, and the raw per-window volume
    /// samples (used by the scorer to flag quiet-while-speaking stretches).
    struct Result {
        let transcript: Transcript
        let report: AnalysisReport
        var volumeSamples: [VolumeSample] = []
        /// True when Deepgram couldn't be reached and the phone transcribed it instead.
        var transcribedOnDevice = false
    }

    /// Takes a video, runs it through every speech service, and returns both the
    /// transcript and the report. `onProgress` is called at the start of each step;
    /// it defaults to a no-op so existing callers are unaffected.
    ///
    /// With `onDeviceFallback`, a Deepgram call that fails for lack of a connection is
    /// retried with on-device transcription (`OnDeviceTranscriber`), so the recording
    /// still gets real feedback offline. Off by default: sessions cache their transcript,
    /// and a cached on-device transcript would stick around after the network returns.
    func run(
        videoURL: URL,
        onDeviceFallback: Bool = false,
        onProgress: @MainActor (Step) -> Void = { _ in }
    ) async throws -> Result {
        // 1. Pull the audio out of the video into a temporary .m4a.
        onProgress(.extractingAudio)
        let audioURL = try await AudioExtractor.extractAudio(from: videoURL)

        // 2. Send the audio to Deepgram. Clean up the temp file afterward,
        //    even if transcription or a later step throws.
        onProgress(.transcribing)
        let transcript: Transcript
        var transcribedOnDevice = false
        do {
            let data = try await DeepgramTranscriptionService().transcribe(fileURL: audioURL)
            transcript = try DeepgramDecoder().decode(data)
        } catch let error where onDeviceFallback && Self.isConnectionError(error) {
            Self.log.notice("Deepgram unreachable (\(error.localizedDescription, privacy: .public)); transcribing on device")
            do {
                transcript = try await OnDeviceTranscriber().transcribe(audioURL: audioURL)
                transcribedOnDevice = true
                Self.log.notice("On-device transcript: \(transcript.words.count) words")
            } catch let fallbackError {
                Self.log.error("On-device transcription failed too: \(String(describing: fallbackError), privacy: .public)")
                try? FileManager.default.removeItem(at: audioURL)
                throw error   // the network error is the one worth showing
            }
        } catch {
            try? FileManager.default.removeItem(at: audioURL)
            throw error
        }
        // Measure volume off the same extracted audio before it's deleted (best-effort).
        let volumeSamples = (try? VolumeAnalyzer().analyze(audioURL: audioURL)) ?? []
        try? FileManager.default.removeItem(at: audioURL)

        // 3. Build the report from the transcript.
        onProgress(.analyzing)
        let report = SpeechReportBuilder().buildReport(from: transcript)
        return Result(transcript: transcript, report: report, volumeSamples: volumeSamples,
                      transcribedOnDevice: transcribedOnDevice)
    }

    /// Deepgram failed because the phone couldn't reach it (offline, dropped or timed-out
    /// connection), as opposed to a bad key or a server error.
    static func isConnectionError(_ error: Error) -> Bool {
        let urlError: URLError
        switch error {
        case DeepgramError.network(let wrapped): urlError = wrapped
        case let wrapped as URLError: urlError = wrapped
        default: return false
        }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut,
             .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed, .callIsActive,
             .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    /// Convenience that returns just the report. Existing callers rely on this.
    func analyze(
        videoURL: URL,
        onProgress: @MainActor (Step) -> Void = { _ in }
    ) async throws -> AnalysisReport {
        try await run(videoURL: videoURL, onProgress: onProgress).report
    }
}
