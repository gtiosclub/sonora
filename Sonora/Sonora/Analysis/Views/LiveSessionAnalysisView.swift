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
        case ready(URL)                              // solo session
        case debateReady(DebateReport, [String: URL]) // two-person debate + per-side clips
        case failed(String)
    }

    private var speechType: SpeechType {
        switch session.mode {
        case .speech: .presentation
        case .debate: .debate
        case .interview: .interview
        }
    }

    /// A live human-vs-human debate gets the two-sided flow (scores for both + winner).
    private var isDebate: Bool {
        session.mode == .debate && session.opponentType == .human && session.participants.count == 2
    }

    /// A debate against the AI has no opponent recording to score, so it runs the solo
    /// delivery analysis instead of the two-sided flow. Shown as a banner so the result
    /// doesn't read like a broken debate (no winner, only your scores).
    private var isAIDebate: Bool {
        session.mode == .debate && session.opponentType == .ai
    }

    private var soloNote: String? {
        isAIDebate
            ? "Practice vs AI — this is your delivery feedback. AI debates aren't scored head-to-head, so there's no winner."
            : nil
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
            case .debateReady(let report, let urls):
                DebateReviewView(report: report, currentUserID: userID,
                                 videoURLs: urls, sessionID: session.id, onFinish: onFinish)
            case .ready(let url):
                SessionReviewView(
                    videoURL: url,
                    speechType: speechType,
                    userID: userID,
                    sessionID: session.id,
                    note: soloNote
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
        if isDebate {
            await prepareDebate()
        } else {
            await prepareSolo()
        }
    }

    private func prepareSolo() async {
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

    /// Debate flow: reuse the stored two-sided report if present; otherwise wait for
    /// both clips to finish uploading, download them, analyze both debaters + judge a
    /// winner, and save it once so both players see the same result.
    private func prepareDebate() async {
        let store = DebateReportStore()
        do {
            if let stored = try? await store.load(sessionID: session.id) {
                phase = .debateReady(stored, [:])   // cached: no local clips to play
                return
            }

            let paths = try await awaitDebateVideoPaths()
            var urls: [String: URL] = [:]
            for (uid, path) in paths {
                if let url = try? await RecordingDownloader.download(path: path) { urls[uid] = url }
            }

            let sides: [(userID: String, videoURL: URL)] = session.participants.compactMap { uid in
                urls[uid].map { (uid, $0) }
            }
            guard sides.count == 2 else { throw PrepError.stillProcessing }

            let report = await DebateAnalyzer().analyze(sides: sides, prompt: session.prompt)

            // Both debaters' devices may analyze independently, so their scores/winner can
            // differ. Converge on ONE report: if the other device already stored one while
            // we were analyzing, keep that; otherwise store ours (and each debater's scores
            // on the session, resolved per user via Session.skillScore(for:)). Then display
            // whatever is authoritative in storage so both ends show identical results.
            if (try? await store.load(sessionID: session.id)) == nil {
                try? await store.save(report, sessionID: session.id)
                try? await AnalysisReportStore().saveDebate(report, sessionID: session.id)
            }
            let authoritative = (try? await store.load(sessionID: session.id)) ?? report
            phase = .debateReady(authoritative, urls)
        } catch let error as PrepError {
            phase = .failed(error.message)
        } catch {
            phase = .failed("We couldn't load the debate recordings. \(error.localizedDescription)")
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

    /// Polls until *both* debaters' clips have finished uploading, returning their
    /// storage paths keyed by userID.
    private func awaitDebateVideoPaths(timeout: TimeInterval = 120) async throws -> [String: String] {
        let ref = Firestore.firestore().collection("Sessions").document(session.id)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let data = (try? await ref.getDocument().data()) ?? [:]
            if let videos = data["videos"] as? [String: String] {
                var paths: [String: String] = [:]
                for uid in session.participants where !(videos[uid] ?? "").isEmpty {
                    paths[uid] = videos[uid]
                }
                if paths.count == session.participants.count { return paths }
            }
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
