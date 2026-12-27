import BitChordCore
import Foundation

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
    func publishNowPlaying(title: String, artist: String, album: String?,
                           artworkURL: String?, isPlaying: Bool, durationSeconds: Int?) async {
        guard let url = statesURL else { return }
        var attributes: [String: Any] = [
            "friendly_name": "Waveon",
            "media_title": title,
            "media_artist": artist,
            "media_content_type": "music",
            "is_playing": isPlaying,
            "app_name": "Waveon",
            "icon": "mdi:music",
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
