import AVFoundation
import AVKit
import BitChordCore
import PlaybackQueue
import StreamResolution
import SwiftUI

// The Watch-video feature (Phase 2). A bottom-row glyph on the player resolves the current track's
// video with `StreamResolver.resolveVideo` and shows it *inline*, in place of the cover art, driven
// by the player's own transport: the picture plays muted and follows the audio engine's play/pause
// and position, so the high-quality audio stream the engine is already playing stays the sound and
// the existing scrubber/play button "just work". Tapping the picture (or the expand glyph) opens the
// native fullscreen player, which takes the audio for as long as it is up and hands it back on close.
//
// Deliberately a separate, best-effort path: the inline layer never feeds the audio engine or its
// cache, so a video that won't resolve can never affect listening. HLS manifests and muxed
// progressive (itag 18/22) are both handled by `StreamResolver.resolveVideo`.

/// Shared video state, held on ``AppModel`` so the control-row glyph and the Now Playing screen's
/// artwork area see the same thing. `@Observable`, so both update when it changes.
@MainActor
@Observable
final class WatchVideoModel {
    /// The video showing inline, or nil when off.
    private(set) var stream: ResolvedVideoStream?
    /// The `videoId` the current ``stream`` was resolved for, so a stream left over from a previous
    /// track can be told apart from one for the track playing now. Cleared with the stream.
    private(set) var streamVideoId: String?
    /// Resolving a stream. The glyph dims while this is true (no spinner, per the motion rule).
    private(set) var resolving = false
    /// A track with no video was asked for; drives the glyph's alert.
    var unavailable = false
    /// The fullscreen player is up over the inline one.
    var fullscreen = false

    /// Whether the audio engine was playing when fullscreen took the audio, so it can be restored.
    @ObservationIgnored private var wasPlayingBeforeFullscreen = false

    var isActive: Bool { stream != nil }

    /// Turn inline video on for the current track, or off if it is already on.
    func toggle(player: PlayerController, resolver: StreamResolver) {
        if isActive {
            close(player: player)
            return
        }
        guard !resolving, let videoId = player.currentSong?.videoId else { return }
        resolving = true
        Task {
            let resolved = await resolver.resolveVideo(videoId)
            resolving = false
            // The track can change while the stream resolves (a skip, or an auto-advance). Don't put
            // up a picture for a song that is no longer playing — it would linger over the new track.
            guard player.currentSong?.videoId == videoId else { return }
            guard let resolved else {
                unavailable = true
                return
            }
            stream = resolved
            streamVideoId = videoId
        }
    }

    /// Turn inline video off, leaving the audio engine playing exactly as it was.
    func close(player: PlayerController) {
        stream = nil
        streamVideoId = nil
        fullscreen = false
    }

    /// The track changed under the video: drop it. The engine is untouched — the new track plays its
    /// own audio, and its video is found on demand if the glyph is tapped again.
    func trackChanged() {
        stream = nil
        streamVideoId = nil
        fullscreen = false
    }

    /// Drop a stream that belongs to a different track than the one playing now. Safe to call on every
    /// track change *and* whenever a player screen appears, from any layout — so a video started on one
    /// track can never linger over the next, even if the track changed while the full player was away
    /// (a skip from the mini player, the Lock Screen, CarPlay, or an auto-advance).
    func reconcile(currentVideoId: String?) {
        guard stream != nil, streamVideoId != currentVideoId else { return }
        trackChanged()
    }

    // MARK: Fullscreen

    /// Enter fullscreen. The fullscreen player owns the audio, so the engine pauses while it is up.
    func enterFullscreen(player: PlayerController) {
        guard isActive, !fullscreen else { return }
        wasPlayingBeforeFullscreen = player.isPlaying
        if player.isPlaying { player.pause() }
        fullscreen = true
    }

    /// Leave fullscreen: bring the engine back to where the video ended and resume if it was playing.
    /// The inline layer then re-syncs to the engine on its own.
    func exitFullscreen(player: PlayerController, at endedAt: TimeInterval) {
        fullscreen = false
        if endedAt > 1 { player.seek(to: endedAt) }
        if wasPlayingBeforeFullscreen { player.play() }
        wasPlayingBeforeFullscreen = false
    }
}

/// A YouTube-style audio/video switch for the top of the player: a frosted pill with a headphones
/// segment (audio — the cover art) and a video segment, the active one lifted. Tapping video resolves
/// and shows the inline picture; tapping headphones returns to the art. Self-contained — it reads the
/// player and the shared model from the environment, so each layout only has to place it.
struct PlayerModeToggle: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var watch = app.watchVideo
        let videoOn = watch.isActive
        HStack(spacing: 0) {
            segment(symbol: "music.note", selected: !videoOn, label: "Audio") {
                if videoOn { watch.close(player: player) }
            }
            segment(symbol: "play.rectangle.fill", selected: videoOn, label: "Watch video") {
                guard !videoOn else { return }
                watch.toggle(player: player, resolver: app.streamResolver)
            }
        }
        .padding(3)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 0.5))
        // No spinner by design (motion): the pill just dims while the stream resolves.
        .opacity(watch.resolving ? 0.6 : 1)
        .disabled(player.currentSong == nil)
        .accessibilityIdentifier("nowPlaying.modeToggle")
        .alert("No video available", isPresented: $watch.unavailable) {
            Button(L10n.ok, role: .cancel) {}
        } message: {
            Text("This track doesn't have a video to watch.")
        }
    }

    private func segment(symbol: String, selected: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.9))
                .frame(width: 40, height: 34)
                .background { if selected { Capsule().fill(.white) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The resolved video shown where the cover art is: muted and synced to the audio engine so the
/// player's own transport (play/pause and scrubbing) drives it. The high-quality audio stream the
/// engine is already playing is the sound; this layer is the picture only. Tapping it, or the expand
/// glyph, opens fullscreen; the close glyph puts it away.
struct InlineVideoSurface: View {
    let stream: ResolvedVideoStream
    var isPlaying: Bool
    var position: TimeInterval
    var onTogglePlay: () -> Void
    var onFullscreen: () -> Void

    var body: some View {
        InlineVideoLayer(url: stream.url, headers: stream.headers, isPlaying: isPlaying, position: position)
            .background(Color.black)
            .contentShape(Rectangle())
            // Tapping the picture plays/pauses (it is driven by the transport); the corner glyph
            // opens fullscreen.
            .onTapGesture { onTogglePlay() }
            .overlay {
                // A centred play glyph while paused, so the picture reads as a real player.
                if !isPlaying {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(.black.opacity(0.4), in: Circle())
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                glyph("arrow.up.left.and.arrow.down.right", label: "Full screen", action: onFullscreen)
            }
            .accessibilityElement(children: .contain)
    }

    private func glyph(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.45), in: Circle())
        }
        .padding(8)
        .accessibilityLabel(label)
    }
}

/// The AVPlayerLayer behind ``InlineVideoSurface``. Plays `url` muted and keeps it in step with the
/// audio engine: it follows the engine's play/pause, and a divergence larger than ``driftTolerance``
/// (a user scrub) re-seeks the picture to the engine's position. Small drift at normal 1× playback
/// is left alone, so there is no twice-a-second re-seek from the position ticks.
private struct InlineVideoLayer: UIViewRepresentable {
    let url: URL
    let headers: [String: String]
    let isPlaying: Bool
    let position: TimeInterval

    func makeUIView(context: Context) -> InlineVideoUIView {
        let view = InlineVideoUIView()
        view.mount(url: url, headers: headers)
        return view
    }

    func updateUIView(_ view: InlineVideoUIView, context: Context) {
        view.mount(url: url, headers: headers)
        view.sync(isPlaying: isPlaying, position: position)
    }

    static func dismantleUIView(_ view: InlineVideoUIView, coordinator: ()) {
        view.tearDown()
    }
}

/// Owns the muted inline player and its layer.
final class InlineVideoUIView: UIView {
    /// A sublayer, not the view's own layer, so its resize happens here with implicit actions off —
    /// the same reason ``PlayerCanvasUIView`` uses one.
    let playerLayer = AVPlayerLayer()
    /// A scrub shows as a gap larger than this between the picture and the engine; normal 1× drift
    /// stays well under it, so the twice-a-second position ticks cause no re-seek.
    private static let driftTolerance: TimeInterval = 0.6

    private var player: AVPlayer?
    private var mountedURL: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        playerLayer.videoGravity = .resizeAspect
        layer.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func mount(url: URL, headers: [String: String]) {
        guard url != mountedURL else { return }
        mountedURL = url
        // Progressive googlevideo URLs are bound to the client that minted them, so their fetch must
        // carry the same headers; HLS manifests need none.
        let asset: AVURLAsset = headers.isEmpty
            ? AVURLAsset(url: url)
            : AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        // Muted, and never the app's audio: the engine is the single sound source.
        player.isMuted = true
        player.allowsExternalPlayback = false
        self.player = player
        playerLayer.player = player
    }

    func sync(isPlaying: Bool, position: TimeInterval) {
        guard let player else { return }
        let current = player.currentTime().seconds
        let currentSafe = current.isFinite ? current : 0
        if position.isFinite, abs(currentSafe - position) > Self.driftTolerance {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600),
                        toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
        }
        if isPlaying {
            if player.timeControlStatus == .paused { player.play() }
        } else {
            if player.timeControlStatus != .paused { player.pause() }
        }
    }

    func tearDown() {
        player?.pause()
        player = nil
        playerLayer.player = nil
        mountedURL = nil
    }
}

/// The native fullscreen video player, wrapping `AVPlayerViewController`. Starts at `startAt`,
/// reports the time it was at when torn down (so the audio engine can resume there), and allows
/// Picture-in-Picture. Used only for the fullscreen presentation over the inline picture, where the
/// video — not the engine — owns the audio.
struct VideoPlayerContainer: UIViewControllerRepresentable {
    let stream: ResolvedVideoStream
    let startAt: TimeInterval
    var onEnd: (TimeInterval) -> Void = { _ in }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let asset: AVURLAsset
        if stream.headers.isEmpty {
            asset = AVURLAsset(url: stream.url)
        } else {
            asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        }
        let avPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        avPlayer.allowsExternalPlayback = true
        context.coordinator.player = avPlayer

        let controller = AVPlayerViewController()
        controller.player = avPlayer
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = false

        if startAt > 1 {
            avPlayer.seek(to: CMTime(seconds: startAt, preferredTimescale: 600))
        }
        avPlayer.play()
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        let seconds = coordinator.player?.currentTime().seconds ?? 0
        coordinator.player?.pause()
        coordinator.onEnd(seconds.isFinite ? seconds : 0)
        controller.player = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd) }

    final class Coordinator {
        var player: AVPlayer?
        let onEnd: (TimeInterval) -> Void
        init(onEnd: @escaping (TimeInterval) -> Void) { self.onEnd = onEnd }
    }
}
