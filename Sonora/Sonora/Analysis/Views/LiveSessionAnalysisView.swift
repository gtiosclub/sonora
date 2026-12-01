//
//  LiveSessionAnalysisView.swift
//  Sonora
//

import SwiftUI
import FirebaseFirestore

/// Shown after a live session ends. The recording is uploaded in the background, so
/// this waits for that storage path to appear on the session, downloads the clip, then
/// hands off to the shared analysis feedback screen. `SessionReviewView` runs the
/// pipelines and — because it gets a `sessionID` + `userID` — saves the scores back
/// onto the session, which is what Home, Progress and Drills read.
struct LiveSessionAnalysisView: View {
    let session: Session
    let userID: String
    /// Dismisses the whole flow (back to where the session was started).
    var onFinish: () -> Void = {}

    @State private var phase: Phase = .preparing

    private enum Phase {
        case preparing
        case ready(URL)
        case failed(String)
    }

    private var speechType: SpeechType {
        switch session.mode {
        case .speech: .presentation
        case .debate: .debate
        case .interview: .interview
        }
    }

    var body: some View {
        Group {
            switch phase {
            case .preparing:
                statusView(
                    title: "Preparing your analysis…",
                    subtitle: "We're processing your recording. This can take a moment.",
                    showsProgress: true
                )
            case .failed(let message):
                statusView(title: "Analysis unavailable", subtitle: message, showsProgress: false)
            case .ready(let url):
                SessionReviewView(
                    videoURL: url,
                    speechType: speechType,
                    userID: userID,
                    sessionID: session.id
                )
                // SessionFeedbackView hides the nav bar, so add an explicit way out.
                .overlay(alignment: .topTrailing) {
                    Button(action: onFinish) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(FeedbackColor.plum)
                            .frame(width: 32, height: 32)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 16)
                }
            }
        }
        .task { await prepare() }
    }

    @ViewBuilder
    private func statusView(title: String, subtitle: String, showsProgress: Bool) -> some View {
        VStack(spacing: 16) {
            if showsProgress {
                ProgressView().scaleEffect(1.3)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(FeedbackColor.plum)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(FeedbackColor.plumSecondary)
                .multilineTextAlignment(.center)
            Button("Close", action: onFinish)
                .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FeedbackColor.background.ignoresSafeArea())
    }

    private func prepare() async {
        guard case .preparing = phase else { return }   // run once
        do {
            let path = try await awaitVideoPath()
            let localURL = try await RecordingDownloader.download(path: path)
            phase = .ready(localURL)
        } catch let error as PrepError {
            phase = .failed(error.message)
        } catch {
            phase = .failed("We couldn't load your session video. \(error.localizedDescription)")
        }
    }

    /// Polls the session document until the recording's storage path is available,
    /// since the upload runs in the background after the session ends.
    private func awaitVideoPath(timeout: TimeInterval = 90) async throws -> String {
        let ref = Firestore.firestore().collection("Sessions").document(session.id)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let data = (try? await ref.getDocument().data()) ?? [:]
            if let path = videoPath(in: data) { return path }
            try? await Task.sleep(nanoseconds: 2_000_000_000)   // 2s between polls
        }
        throw PrepError.stillProcessing
    }

    /// Prefers this user's own clip; falls back to the merged/own `video`.
    private func videoPath(in data: [String: Any]) -> String? {
        if let videos = data["videos"] as? [String: String],
           let mine = videos[userID], !mine.isEmpty {
            return mine
        }
        if let video = data["video"] as? String, !video.isEmpty {
            return video
        }
        return nil
    }

    private enum PrepError: Error {
        case stillProcessing
        var message: String {
            switch self {
            case .stillProcessing:
                return "Your recording is still uploading. You can review this session from your history in a minute."
            }
        }
    }
}
