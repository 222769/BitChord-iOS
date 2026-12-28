import ActivityKit
import Foundation

/// The now-playing Live Activity: the Dynamic Island presentation and the Lock Screen banner for
/// the current track. Compiled into both the app (which starts, updates and ends the activity in
/// `NowPlayingLiveActivityController`) and the widget extension (which draws it in
/// `NowPlayingLiveActivity`). Tapping it opens the full player via `SharedConstants.openPlayerURL`,
/// the same deep link the home-screen widgets use — which is what makes the Dynamic Island take you
/// to the current song, like Spotify and YouTube Music.
struct NowPlayingActivityAttributes: ActivityAttributes {
    /// The live content, refreshed from the same ``NowPlayingSnapshot`` the home-screen widget uses.
    public struct ContentState: Codable, Hashable {
        public var title: String
        public var artist: String
        public var isPlaying: Bool
        /// The current cover's file name in the App Group container, read by the widget.
        public var artworkFileName: String?
        public var positionMs: Int64
        public var durationMs: Int64
        public var updatedAt: Date

        public init(title: String, artist: String, isPlaying: Bool, artworkFileName: String?,
                    positionMs: Int64, durationMs: Int64, updatedAt: Date) {
            self.title = title
            self.artist = artist
            self.isPlaying = isPlaying
            self.artworkFileName = artworkFileName
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.updatedAt = updatedAt
        }
    }
}

extension NowPlayingActivityAttributes.ContentState {
    init(snapshot: NowPlayingSnapshot) {
        self.init(title: snapshot.title, artist: snapshot.artist, isPlaying: snapshot.isPlaying,
                  artworkFileName: snapshot.artworkFileName, positionMs: snapshot.positionMs,
                  durationMs: snapshot.durationMs, updatedAt: snapshot.updatedAt)
    }

    /// The saved cover in the App Group container, if any (the widget draws from local data).
    var artworkFileURL: URL? {
        guard let artworkFileName, let root = NowPlayingSnapshot.containerURL else { return nil }
        return root.appending(path: artworkFileName)
    }

    /// Progress drawn without reloading every second (reuses the widget's rule).
    var progress: WidgetProgress {
        guard durationMs > 0 else { return .paused(0) }
        let position = min(max(positionMs, 0), durationMs)
        guard isPlaying else { return .paused(Double(position) / Double(durationMs)) }
        let start = updatedAt.addingTimeInterval(-Double(position) / 1000)
        return .playing(start...start.addingTimeInterval(Double(durationMs) / 1000))
    }
}
