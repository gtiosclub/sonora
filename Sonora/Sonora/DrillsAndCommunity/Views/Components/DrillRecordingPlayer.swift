//
//  DrillRecordingPlayer.swift
//  Sonora
//
//  Plays a saved drill recording (Past drills and posts). The file is downloaded
//  only when tapped, so a list or the feed doesn't fetch every recording.
//

import SwiftUI
import AVKit

struct DrillRecordingPlayer: View {
    /// Where the recording is stored (Drill.recordingPath / Post.recordingPath).
    let path: String
    /// true = video, false = audio only.
    let isVideo: Bool

    @State private var player: AVPlayer?
    @State private var isLoading = false
    @State private var failed = false

    var body: some View {
        Group {
            if let player {
                if isVideo {
                    VideoPlayer(player: player)
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    AudioControls(player: player)
                }
            } else {
                loadButton
            }
        }
        .onDisappear { player?.pause() }
    }

    private var loadButton: some View {
        Button {
            Task { await load() }
        } label: {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView().tint(HomeColor.purple)
                } else {
                    Image(systemName: isVideo ? "play.rectangle.fill" : "play.circle.fill")
                        .font(.title3)
                }
                Text(failed ? "Couldn't load the recording. Tap to try again."
                     : isVideo ? "Play video response" : "Play audio response")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(HomeColor.purple)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xEDEBF8), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel(isVideo ? "Play video response" : "Play audio response")
    }

    private func load() async {
        isLoading = true
        failed = false
        defer { isLoading = false }
        do {
            let url = try await RecordingUploader.download(path: path)
            // Playback category so it's heard even with the silent switch on.
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let player = AVPlayer(url: url)
            self.player = player
            player.play()
        } catch {
            print("Loading drill recording failed: \(error)")
            failed = true
        }
    }
}

/// Play/pause, progress and time for an audio-only recording.
private struct AudioControls: View {
    let player: AVPlayer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let current = max(0, player.currentTime().seconds.finiteOrZero)
            let total = (player.currentItem?.duration.seconds).map(\.finiteOrZero) ?? 0
            let isPlaying = player.timeControlStatus != .paused

            HStack(spacing: 12) {
                Button {
                    if isPlaying {
                        player.pause()
                    } else {
                        // Start over once it reached the end.
                        if total > 0, current >= total - 0.1 { player.seek(to: .zero) }
                        player.play()
                    }
                } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(HomeColor.purple)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")

                ProgressView(value: total > 0 ? min(current / total, 1) : 0)
                    .tint(HomeColor.purple)

                Text("\(Self.time(current)) / \(Self.time(total))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(HomeColor.inactive)
            }
            .padding(12)
            .background(Color(hex: 0xEDEBF8), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private static func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private extension Double {
    var finiteOrZero: Double { isFinite ? self : 0 }
}
