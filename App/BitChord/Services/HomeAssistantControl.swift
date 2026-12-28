import Foundation
import UIKit

/// The live control link that turns Waveon into a Home Assistant `media_player`. Home Assistant (the
/// companion "Waveon" HACS integration) fires a `waveon_command` event for each transport command;
/// this holds a WebSocket to HA's `/api/websocket`, authenticates with the user's token, subscribes to
/// that event and runs each command on the player. Playback state flows back the other way through the
/// usual now-playing push (``HomeAssistantObserver``), so the HA entity reflects the result.
///
/// iOS keeps this socket open only while the app is active or playing audio, so it reconnects whenever
/// the app returns to the foreground and retries with a capped backoff while a session is live. Nothing
/// about any particular server is baked in — the address and token are the user's own, read at runtime.
@MainActor
final class HomeAssistantControlChannel {
    static let commandEvent = "waveon_command"

    private let settings: HomeAssistantSettings
    private weak var player: PlayerController?
    private var task: URLSessionWebSocketTask?
    private var running = false
    /// Bumped on every (re)connect request so a stale read loop knows to bow out.
    private var generation = 0
    private var nextMessageId = 1

    init(settings: HomeAssistantSettings = .shared, player: PlayerController) {
        self.settings = settings
        self.player = player
        NotificationCenter.default.addObserver(
            self, selector: #selector(appBecameActive),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func appBecameActive() { reconnect() }

    /// (Re)starts the link if Home Assistant is configured and enabled; otherwise tears it down.
    func reconnect() {
        generation += 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        guard settings.activeClient != nil else { running = false; return }
        running = true
        let gen = generation
        Task { await connectLoop(generation: gen) }
    }

    /// Reconnects for the lifetime of a session, waiting a little longer after each drop.
    private func connectLoop(generation gen: Int) async {
        var backoffSeconds: UInt64 = 2
        while running, gen == generation {
            guard settings.activeClient != nil, let url = webSocketURL(from: settings.baseURL) else { return }
            await runSession(url: url, token: settings.token, generation: gen)
            guard running, gen == generation else { return }
            try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
            backoffSeconds = min(backoffSeconds * 2, 30)
        }
    }

    /// One connection: handshake, auth, subscribe, then read commands until the socket drops.
    private func runSession(url: URL, token: String, generation gen: Int) async {
        let ws = URLSession(configuration: .default).webSocketTask(with: url)
        task = ws
        ws.resume()
        defer { ws.cancel(with: .goingAway, reason: nil) }
        do {
            guard try await receiveJSON(ws)["type"] as? String == "auth_required" else { return }
            try await send(ws, ["type": "auth", "access_token": token])
            guard try await receiveJSON(ws)["type"] as? String == "auth_ok" else { return }
            let subscribeId = nextMessageId; nextMessageId += 1
            try await send(ws, ["id": subscribeId, "type": "subscribe_events", "event_type": Self.commandEvent])
            while running, gen == generation {
                let message = try await receiveJSON(ws)
                guard message["type"] as? String == "event",
                      let event = message["event"] as? [String: Any],
                      event["event_type"] as? String == Self.commandEvent,
                      let data = event["data"] as? [String: Any] else { continue }
                handle(command: data["command"] as? String, value: data["value"])
            }
        } catch {
            // Drops fall through to the reconnect in connectLoop.
        }
    }

    private func handle(command: String?, value: Any?) {
        guard let command, let player else { return }
        switch command {
        case "play": player.play()
        case "pause", "stop": player.pause()
        case "play_pause", "toggle": player.togglePlayPause()
        case "next": _ = player.next()
        case "previous", "prev": _ = player.previous()
        case "seek":
            if let seconds = (value as? NSNumber)?.doubleValue { player.seek(to: seconds) }
        default: break
        }
    }

    // MARK: - WebSocket helpers

    private func send(_ ws: URLSessionWebSocketTask, _ json: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: json)
        try await ws.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private func receiveJSON(_ ws: URLSessionWebSocketTask) async throws -> [String: Any] {
        switch try await ws.receive() {
        case .string(let text):
            return (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        case .data(let data):
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        @unknown default:
            return [:]
        }
    }

    /// Turns the stored HTTP(S) base URL into the `ws(s)://…/api/websocket` endpoint.
    private func webSocketURL(from baseURL: String) -> URL? {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("https://") { text = "wss://" + text.dropFirst(8) }
        else if lower.hasPrefix("http://") { text = "ws://" + text.dropFirst(7) }
        else { text = "ws://" + text }
        return URL(string: text + "/api/websocket")
    }
}
