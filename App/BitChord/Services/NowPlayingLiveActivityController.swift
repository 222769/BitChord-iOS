import ActivityKit
import Foundation
import UIKit
import os

/// Starts, updates and ends the now-playing Live Activity (the Dynamic Island pill and the Lock
/// Screen banner), driven by the same ``NowPlayingSnapshot`` the home-screen widget uses. The
/// activity's tap target is `bitchord://player`, so tapping the Dynamic Island opens Waveon on the
/// current song — the behaviour the system now-playing pill can't give (it only foregrounds the app).
@MainActor
final class NowPlayingLiveActivityController {
    static let shared = NowPlayingLiveActivityController()

    private var activity: Activity<NowPlayingActivityAttributes>?
    /// The last visible face pushed: title, artist, play state, cover. The progress bar advances on
    /// its own (`timerInterval`), so a plain position tick needs no update — only a face change does.
    private var lastFace: Face?
    private let log = Logger(subsystem: "com.music.bitchord", category: "LiveActivity")

    private struct Face: Equatable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var artworkFileName: String?
    }

    private var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Reflect the latest snapshot: start the activity if there isn't one, else update it.
    func update(with snapshot: NowPlayingSnapshot) {
        guard enabled else { return }
        let face = Face(title: snapshot.title, artist: snapshot.artist,
                        isPlaying: snapshot.isPlaying, artworkFileName: snapshot.artworkFileName)
        let content = ActivityContent(state: NowPlayingActivityAttributes.ContentState(snapshot: snapshot), staleDate: nil)

        if let activity {
            // Skip pure progress ticks; the bar self-advances. Only push a changed face.
            guard face != lastFace else { return }
            lastFace = face
            Task { await activity.update(content) }
            return
        }
        lastFace = face
        // Re-adopt an activity this process already owns (e.g. after a scene reconnect) before starting a new one.
        if let existing = Activity<NowPlayingActivityAttributes>.activities.first {
            activity = existing
            Task { await existing.update(content) }
            return
        }
        // iOS only allows *starting* a Live Activity from the foreground; attempting it in the
        // background throws (and has been a source of instability). Start it on the next foreground
        // playback change instead.
        guard UIApplication.shared.applicationState == .active else { return }
        do {
            activity = try Activity.request(attributes: NowPlayingActivityAttributes(), content: content, pushType: nil)
        } catch {
            log.error("Could not start now-playing Live Activity: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Nothing is playing any more: end the activity (and any strays this process owns).
    func end() {
        let current = activity
        activity = nil
        lastFace = nil
        guard current != nil || !Activity<NowPlayingActivityAttributes>.activities.isEmpty else { return }
        Task {
            await current?.end(nil, dismissalPolicy: .immediate)
            for stray in Activity<NowPlayingActivityAttributes>.activities {
                await stray.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
