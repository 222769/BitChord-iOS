import AVFoundation
import AVKit
import BitChordCore
import PlaybackQueue
import StreamResolution
import SwiftUI

// The Watch-video feature (Phase 1). A bottom-row glyph on the player resolves the current track's
// video with `StreamResolver.resolveVideo` and plays it in the native `AVPlayerViewController`,
// which gives fullscreen, scrubbing, AirPlay and Picture-in-Picture for free. The audio engine
// pauses while the video is up and resumes — moved to where the video left off — when it closes.
//
// Deliberately a separate, best-effort path: it never feeds the audio engine or its cache, so a
// video that won't resolve can never affect listening. HLS manifests play with their own audio and
// adaptive quality; muxed progressive (itag 18/22) is the fallback. Later phases move the video
// inline into the player and add a quality picker.

/// Identifiable session so `.fullScreenCover(item:)` can drive presentation.
private struct WatchVideoSession: Identifiable {
    let id = UUID()
    let stream: ResolvedVideoStream
    let startAt: TimeInterval
}

/// A player bottom-row glyph that opens the current track's video. Self-contained: it reads the
/// player and app model from the environment and owns its own presentation, so the control row only
/// has to place it.
struct WatchVideoGlyph: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app

    @State private var session: WatchVideoSession?
    @State private var resolving = false
    @State private var unavailable = false
    /// Whether the audio engine was playing when the video opened, so we know whether to resume.
    @State private var wasPlaying = false
    /// Where the video was when it closed, to bring the audio engine back to the same spot.
    @State private var endedAt: TimeInterval = 0

    var body: some View {
        BottomGlyph(symbol: "video.fill", highlighted: session != nil, label: "Watch video") {
            guard !resolving else { return }
            watch()
        }
        .accessibilityIdentifier("nowPlaying.watchVideo")
        // No spinner by design (motion): the glyph just dims while the stream resolves.
        .opacity(resolving ? 0.4 : 1)
        .disabled(resolving || player.currentSong == nil)
        .fullScreenCover(item: $session, onDismiss: resumeAudio) { session in
            VideoPlayerContainer(stream: session.stream, startAt: session.startAt) { endedAt = $0 }
                .ignoresSafeArea()
                .background(Color.black.ignoresSafeArea())
        }
        .alert("No video available", isPresented: $unavailable) {
            Button(L10n.ok, role: .cancel) {}
        } message: {
            Text("This track doesn't have a video to watch.")
        }
    }

    private func watch() {
        guard let videoId = player.currentSong?.videoId else { return }
        let startAt = player.position
        resolving = true
        Task {
            let resolved = await app.streamResolver.resolveVideo(videoId)
            resolving = false
            guard let resolved else {
                unavailable = true
                return
            }
            wasPlaying = player.isPlaying
            endedAt = 0
            if wasPlaying { player.pause() }
            session = WatchVideoSession(stream: resolved, startAt: startAt)
        }
    }

    private func resumeAudio() {
        if endedAt > 1 { player.seek(to: endedAt) }
        if wasPlaying { player.play() }
    }
}

/// The native iOS video player, wrapping `AVPlayerViewController`. Starts at `startAt`, reports the
/// time it was at when torn down (so audio can resume there), and allows Picture-in-Picture.
private struct VideoPlayerContainer: UIViewControllerRepresentable {
    let stream: ResolvedVideoStream
    let startAt: TimeInterval
    var onEnd: (TimeInterval) -> Void = { _ in }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        // Progressive googlevideo URLs are bound to the client that minted them, so their fetch must
        // carry the same headers; HLS manifests need none.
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
