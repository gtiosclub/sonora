//
//  FeedbackVideoPlayer.swift
//  Sonora
//
//  The video card on the session feedback screens: our own controls (play/pause,
//  scrubber with a pin per moment, speed, mute, fullscreen) drawn over an
//  AVPlayerLayer, so the moment pins can sit right on the scrubber.
//

import SwiftUI
import AVKit

// MARK: - Playback state

/// Owns the AVPlayer and publishes the time / play state the controls draw from.
@MainActor
@Observable
final class PlaybackController {
    private(set) var player: AVPlayer?
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var rate: Float = 1
    private(set) var isMuted = false

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var loadedURL: URL?
    /// True while a precise seek is in flight. The periodic observer reports the player's
    /// *old* position until the seek lands, so we hold `currentTime` at the seek target
    /// while this is set — otherwise the transcript highlight flickers back and forth
    /// between the old line and the tapped line until the seek completes.
    @ObservationIgnored private var isSeeking = false

    static let rates: [Float] = [1, 1.25, 1.5, 2, 0.75]

    func load(_ url: URL?) {
        guard let url, url != loadedURL else { return }
        tearDown()
        loadedURL = url

        // Playback category so audio is heard even with the silent switch on.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)

        let player = AVPlayer(url: url)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return }
                // While a seek is resolving the player still reports its old time; keep the
                // optimistic target set in `seek(to:)` so the highlight doesn't bounce.
                if !self.isSeeking {
                    self.currentTime = time.seconds.isFinite ? time.seconds : 0
                }
                self.isPlaying = player.timeControlStatus != .paused
            }
        }

        Task {
            if let seconds = try? await player.currentItem?.asset.load(.duration).seconds,
               seconds.isFinite {
                duration = seconds
            }
        }
    }

    func togglePlay() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0, currentTime >= duration - 0.1 { seek(to: 0, play: false) }
            player.playImmediately(atRate: rate)
            isPlaying = true
        }
    }

    func seek(to seconds: TimeInterval, play: Bool = true) {
        guard let player else { return }
        let clamped = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = clamped
        isSeeking = true
        if play {
            player.playImmediately(atRate: rate)
            isPlaying = true
        }
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            // A newer seek cancels this one (finished == false); only the final seek clears
            // the flag, so `currentTime` is held at the target until the player catches up.
            guard finished, let self else { return }
            Task { @MainActor in self.isSeeking = false }
        }
    }

    func cycleRate() {
        let index = Self.rates.firstIndex(of: rate) ?? 0
        rate = Self.rates[(index + 1) % Self.rates.count]
        if isPlaying { player?.rate = rate }
    }

    func toggleMute() {
        isMuted.toggle()
        player?.isMuted = isMuted
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func tearDown() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player = nil
        loadedURL = nil
        currentTime = 0
        duration = 0
        isPlaying = false
        isSeeking = false
    }
}

// MARK: - Video card

struct FeedbackVideoCard: View {
    let controller: PlaybackController
    /// Moments to pin on the scrubber.
    let findings: [Finding]
    /// Start of the selected moment, drawn as the bigger orange pin.
    var selectedStart: TimeInterval? = nil
    /// Fallback length (e.g. transcript length) used until the video reports its own.
    var fallbackDuration: TimeInterval = 1
    var onPinTap: (Finding) -> Void = { _ in }

    @State private var showFullscreen = false

    private var timelineDuration: TimeInterval {
        max(controller.duration > 0 ? controller.duration : fallbackDuration, 1)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [FeedbackColor.videoTop, FeedbackColor.videoBottom],
                           startPoint: .top, endPoint: .bottom)

            if let player = controller.player {
                PlayerLayerView(player: player)
            }

            // Darken the bottom so the controls stay readable over bright video.
            LinearGradient(colors: [.clear, .black.opacity(0.45)],
                           startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    statusChip
                }
                Spacer()
                playButton
                Spacer()
                controls
            }
            .padding(12)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(FeedbackColor.cardBorder, lineWidth: 1)
        )
        .fullScreenCover(isPresented: $showFullscreen) {
            fullscreenPlayer
        }
    }

    // MARK: Pieces

    private var statusChip: some View {
        Text("\(controller.isPlaying ? "Playing" : "Paused") · \(controller.currentTime.asClock)")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(FeedbackColor.plum)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(FeedbackColor.lavender, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }

    private var playButton: some View {
        Button { controller.togglePlay() } label: {
            Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(FeedbackColor.orange, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(controller.player == nil)
        .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
    }

    private var controls: some View {
        VStack(spacing: 6) {
            scrubber
                .frame(height: 26)
            HStack(spacing: 16) {
                Text("\(controller.currentTime.asClock) / \(timelineDuration.asClock)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                Spacer()
                Button(rateLabel) { controller.cycleRate() }
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityLabel("Playback speed \(rateLabel)")
                Button { controller.toggleMute() } label: {
                    Image(systemName: controller.isMuted ? "speaker.slash" : "speaker.wave.2")
                }
                .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")
                Button { showFullscreen = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .accessibilityLabel("Full screen")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            .disabled(controller.player == nil)
        }
    }

    private var rateLabel: String {
        let rate = controller.rate
        return rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted())×"
    }

    /// Track + played fill + a lollipop pin per moment. Drag or tap the track to seek.
    private var scrubber: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let trackY = geo.size.height - 3
            let progress = CGFloat(min(controller.currentTime / timelineDuration, 1))

            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(Color.white.opacity(0.7))
                    .frame(width: width, height: 3)
                    .offset(y: trackY - 1.5)
                Capsule()
                    .fill(FeedbackColor.plum)
                    .frame(width: width * progress, height: 3)
                    .offset(y: trackY - 1.5)

                ForEach(Array(findings.enumerated()), id: \.offset) { _, finding in
                    let x = width * CGFloat(min(max(finding.start / timelineDuration, 0), 1))
                    let selected = selectedStart.map { abs($0 - finding.start) < 0.01 } ?? false
                    MomentPin(selected: selected)
                        .position(x: x, y: trackY - (selected ? 9 : 8))
                        .onTapGesture { onPinTap(finding) }
                        .accessibilityElement()
                        .accessibilityLabel("\(finding.start.asClock), \(finding.message)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { onPinTap(finding) }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        controller.seek(to: Double(fraction) * timelineDuration,
                                        play: controller.isPlaying)
                    }
            )
        }
    }

    private var fullscreenPlayer: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player = controller.player {
                VideoPlayer(player: player).ignoresSafeArea()
            }
            Button { showFullscreen = false } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.5), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close full screen")
        }
    }
}

/// Small circle on a stem, like the pins in the Figma. Selected = bigger, solid orange.
private struct MomentPin: View {
    let selected: Bool

    var body: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(selected ? FeedbackColor.orange : FeedbackColor.yellow)
                .overlay(Circle().stroke(FeedbackColor.orange, lineWidth: 1.5))
                .frame(width: selected ? 13 : 9, height: selected ? 13 : 9)
            Rectangle()
                .fill(FeedbackColor.orange)
                .frame(width: 1.5, height: selected ? 6 : 8)
        }
        .frame(width: 24, height: 24) // bigger tap target than the drawing
        .contentShape(Rectangle())
    }
}

/// Bare AVPlayerLayer with no system controls, so ours can sit on top.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
