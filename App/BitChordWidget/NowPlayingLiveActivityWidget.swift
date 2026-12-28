import ActivityKit
import SwiftUI
import WidgetKit

/// Draws the now-playing Live Activity: the compact/expanded/minimal Dynamic Island and the Lock
/// Screen banner. The whole surface deep-links to the player (`SharedConstants.openPlayerURL`), so
/// tapping the Dynamic Island opens Waveon on the current song.
struct NowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingActivityAttributes.self) { context in
            LiveActivityBanner(state: context.state)
                .widgetURL(SharedConstants.openPlayerURL)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveActivityArtwork(state: context.state, size: 44)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title).font(.headline).lineLimit(1)
                        Text(context.state.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveActivityProgress(state: context.state)
                }
            } compactLeading: {
                LiveActivityArtwork(state: context.state, size: 22)
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } minimal: {
                LiveActivityArtwork(state: context.state, size: 22)
            }
            .widgetURL(SharedConstants.openPlayerURL)
        }
    }
}

/// The current cover, read from the App Group container the app writes it to.
private struct LiveActivityArtwork: View {
    let state: NowPlayingActivityAttributes.ContentState
    var size: CGFloat

    var body: some View {
        Group {
            if let url = state.artworkFileURL, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.08))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// The Lock Screen / banner presentation: cover, title, artist, progress and play state.
private struct LiveActivityBanner: View {
    let state: NowPlayingActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 12) {
            LiveActivityArtwork(state: state, size: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title).font(.headline).lineLimit(1)
                Text(state.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                LiveActivityProgress(state: state)
            }
            Spacer(minLength: 0)
            Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
    }
}

/// A progress bar that advances on its own while playing (no reloads), still when paused.
private struct LiveActivityProgress: View {
    let state: NowPlayingActivityAttributes.ContentState

    var body: some View {
        switch state.progress {
        case .playing(let range):
            ProgressView(timerInterval: range, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(.white)
        case .paused(let fraction):
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(.white)
        }
    }
}
