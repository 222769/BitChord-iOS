import BitChordCore
import Foundation

/// One Home Assistant `media_player` entity the user can send the current track to.
struct HAMediaPlayer: Identifiable, Hashable, Sendable {
    let id: String   // the entity_id, e.g. "media_player.living_room"
    var name: String
}

/// Publishes what's playing to a Home Assistant instance over its REST API, so a dashboard card or
/// automation can react to it. The app POSTs to `/api/states/sensor.waveon_now_playing`: the state
/// is the track title and the attributes carry the artist, album, artwork and play/pause flag in
/// the `media_*` shape Home Assistant's media cards already understand.
///
/// This is a push-only integration — Waveon never reads HA state or control commands back.
struct HomeAssistantClient: Sendable {
    let baseURL: String
    let token: String

    static let entityID = "sensor.waveon_now_playing"

    /// The normalised server root (scheme added, trailing slashes removed), or nil when blank.
    private var root: URL? {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://"), !lower.hasPrefix("https://") { text = "http://" + text }
        return URL(string: text)
    }

    var isConfigured: Bool { root != nil && !token.isEmpty }

    /// Pushes the current track. Silent on failure — a sensor that stops updating is the only
    /// signal needed, and a home-network POST that times out should never surface in the UI.
    func publishNowPlaying(title: String, artist: String, album: String?, artworkURL: String?,
                           isPlaying: Bool, positionSeconds: Int, durationSeconds: Int?) async {
        guard let url = statesURL else { return }
        var attributes: [String: Any] = [
            "friendly_name": "Waveon",
            "media_title": title,
            "media_artist": artist,
            "media_content_type": "music",
            "is_playing": isPlaying,
            "app_name": "Waveon",
            "icon": "mdi:music",
            // media_position + media_position_updated_at let an HA media card animate the progress
            // bar between pushes, so a refresh every ~20s is enough to keep it accurate.
            "media_position": max(positionSeconds, 0),
            "media_position_updated_at": ISO8601DateFormatter().string(from: Date()),
        ]
        if let album, !album.isEmpty { attributes["media_album_name"] = album }
        if let artworkURL, !artworkURL.isEmpty { attributes["entity_picture"] = artworkURL }
        if let durationSeconds, durationSeconds > 0 { attributes["media_duration"] = durationSeconds }
        await post(url, json: ["state": title.isEmpty ? "idle" : title, "attributes": attributes])
    }

    /// Marks the sensor idle when nothing is playing.
    func clearNowPlaying() async {
        guard let url = statesURL else { return }
        await post(url, json: [
            "state": "idle",
            "attributes": ["friendly_name": "Waveon", "is_playing": false, "app_name": "Waveon", "icon": "mdi:music"],
        ])
    }

    /// Only the players **Music Assistant** actually controls — the ones `music_assistant.play_media`
    /// can stream to. This deliberately excludes media players MA can't drive (e.g. Amazon Echo /
    /// Alexa devices, which Amazon doesn't allow third parties to cast to), so the user isn't offered
    /// a speaker that would silently fail. Resolved on the user's own instance via a template over the
    /// `music_assistant` integration's entities — nothing about any particular server is baked in.
    func mediaPlayers() async -> [HAMediaPlayer] {
        guard let url = root?.appending(path: "api/template") else { return [] }
        // Build a JSON array of {id,name} for each available Music Assistant media_player.
        let template = "{% set ns = namespace(items=[]) %}"
            + "{% for e in integration_entities('music_assistant') if e.startswith('media_player.')"
            + " and states(e) not in ['unavailable', 'unknown'] %}"
            + "{% set ns.items = ns.items + [{'id': e, 'name': state_attr(e, 'friendly_name') or e}] %}"
            + "{% endfor %}{{ ns.items | tojson }}"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["template": template])
        request.timeoutInterval = 12
        guard let data = try? await URLSession.shared.data(for: request).0,
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var players: [HAMediaPlayer] = []
        for item in items {
            guard let id = item["id"] as? String else { continue }
            let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespaces)
            players.append(HAMediaPlayer(id: id, name: (name?.isEmpty == false ? name! : id)))
        }
        return players.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Asks Music Assistant to play a track on one of its players by name. Music Assistant resolves
    /// the match against whatever providers the user has set up (YouTube Music, Spotify, local, …),
    /// so the speaker streams it directly — the phone is free to stop. Returns whether HA accepted
    /// the service call.
    @discardableResult
    func playOnAssistant(entityId: String, title: String, artist: String) async -> Bool {
        guard let url = root?.appending(path: "api/services/music_assistant/play_media") else { return false }
        var json: [String: Any] = [
            "entity_id": entityId,
            "media_id": title,
            "media_type": "track",
        ]
        let artist = artist.trimmingCharacters(in: .whitespaces)
        if !artist.isEmpty { json["artist"] = artist }
        return await post(url, json: json)
    }

    /// True when the API answers and the token is accepted (`GET /api/` → 200).
    func testConnection() async -> Bool {
        guard let url = root?.appending(path: "api/") else { return false }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        guard let response = try? await URLSession.shared.data(for: request).1 else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private var statesURL: URL? { root?.appending(path: "api/states/\(Self.entityID)") }

    @discardableResult
    private func post(_ url: URL, json: [String: Any]) async -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: json) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 10
        let response = try? await URLSession.shared.data(for: request).1
        guard let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        return (200...201).contains(status)
    }
}

/// The user's Home Assistant settings. The base URL and the on/off switch live in `UserDefaults`;
/// the long-lived access token is a secret, so it lives in the Keychain (via ``CredentialStoring``),
/// never in a backup or a plist. Mirrors how WebDAV/SMB keep their passwords.
@MainActor
@Observable
final class HomeAssistantSettings {
    static let shared = HomeAssistantSettings()

    private let defaults: UserDefaults
    private let credentials: CredentialStoring
    private let enabledKey = "homeAssistant.enabled"
    private let baseURLKey = "homeAssistant.baseURL"
    private let tokenKey = "homeAssistant.token"

    var enabled: Bool { didSet { defaults.set(enabled, forKey: enabledKey) } }
    var baseURL: String { didSet { defaults.set(baseURL, forKey: baseURLKey) } }
    var token: String { didSet { try? credentials.setString(token, forKey: tokenKey) } }

    init(defaults: UserDefaults = .standard, credentials: CredentialStoring = KeychainStore()) {
        self.defaults = defaults
        self.credentials = credentials
        enabled = defaults.bool(forKey: enabledKey)
        baseURL = defaults.string(forKey: baseURLKey) ?? ""
        token = (try? credentials.string(forKey: tokenKey)) ?? ""
    }

    /// A client ready to publish, or nil when the integration is off or not yet configured.
    var activeClient: HomeAssistantClient? {
        guard enabled else { return nil }
        let client = HomeAssistantClient(baseURL: baseURL, token: token)
        return client.isConfigured ? client : nil
    }
}

/// Mirrors playback to Home Assistant, driven by the player's own event stream (the same feed that
/// powers scrobbling, Discord presence and the widget). It reports the playhead too, so an HA media
/// card can draw a live progress bar; the ~5s progress ticks are throttled to roughly one push every
/// 20s while a track plays, with an immediate push on track change, play/pause and seek.
@MainActor
final class HomeAssistantObserver: PlaybackEventObserver {
    private let settings: HomeAssistantSettings
    private var lastKey: String?
    private var lastPublishedAt: Date?

    init(settings: HomeAssistantSettings = .shared) {
        self.settings = settings
    }

    private func publish(_ song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard let client = settings.activeClient else { return }
        lastKey = key(for: song, isPlaying: isPlaying)
        lastPublishedAt = Date()
        let position = positionMs > 0 ? Int(positionMs / 1_000) : 0
        let duration = durationMs > 0 ? Int(durationMs / 1_000) : nil
        Task {
            await client.publishNowPlaying(
                title: song.title, artist: song.artist, album: song.albumName,
                artworkURL: song.artworkAt(ArtworkSize.lockScreen), isPlaying: isPlaying,
                positionSeconds: position, durationSeconds: duration)
        }
    }

    private func key(for song: Song, isPlaying: Bool) -> String { "\(song.videoId)\u{1F}\(isPlaying)" }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool,
                  previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        publish(song, positionMs: 0, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        publish(song, positionMs: positionMs, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard settings.activeClient != nil else { return }
        // A card already up for this track and play-state only needs refreshing occasionally.
        if key(for: song, isPlaying: isPlaying) == lastKey,
           let at = lastPublishedAt, Date().timeIntervalSince(at) < 20 { return }
        publish(song, positionMs: positionMs, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playbackDidStop() {
        lastKey = nil
        lastPublishedAt = nil
        guard let client = settings.activeClient else { return }
        Task { await client.clearNowPlaying() }
    }
}
