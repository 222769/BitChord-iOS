import BitChordCore
import Foundation
import Network
import UIKit

/// A small HTTP server that the app hosts on the local network so a plain browser — a car's built-in
/// screen, a passenger's phone — can see what's playing and control it (play/pause, skip). No app or
/// pairing needed on the other device: you type the phone's `http://<ip>:<port>` into the browser.
///
/// It is deliberately LAN-only and unauthenticated: anyone who can reach the phone on the network can
/// control playback. It runs only while Waveon is in the foreground or playing audio (iOS suspends it
/// otherwise), which is exactly when it's wanted in a car. Backed by Apple's Network framework, so no
/// third-party dependency. State is kept in a lock-guarded snapshot the connection queue reads; the
/// snapshot is refreshed by ``CarRemoteObserver`` on the main actor.

/// A Sendable copy of "now playing" for the server to serve without touching the main actor.
struct CarNowPlaying: Sendable {
    var title = ""
    var artist = ""
    var artworkURL = ""
    var isPlaying = false
    var position = 0            // seconds into the track
    var duration = 0           // track length in seconds (0 = unknown)
    var updatedAt = Date()
    var hasTrack = false
}

/// On/off and port for the web remote. The toggle lives in Settings.
@MainActor
@Observable
final class CarRemoteSettings {
    static let shared = CarRemoteSettings()
    private let defaults = UserDefaults.standard
    private static let enabledKey = "carRemote.enabled"
    private static let portKey = "carRemote.port"

    var enabled: Bool { didSet { defaults.set(enabled, forKey: Self.enabledKey) } }
    /// Default 8787; kept in the normal user-port range.
    var port: Int { didSet { defaults.set(port, forKey: Self.portKey) } }

    private init() {
        enabled = defaults.bool(forKey: Self.enabledKey)
        let stored = defaults.integer(forKey: Self.portKey)
        port = (1024...65535).contains(stored) ? stored : 8787
    }
}

final class CarRemoteServer: @unchecked Sendable {
    static let shared = CarRemoteServer()

    /// What the server is doing, for the Settings screen to show.
    enum Status: Sendable, Equatable {
        case off
        case starting
        case running(UInt16)
        case unavailable
    }

    private let queue = DispatchQueue(label: "net.hxmedia.waveon.carremote")
    private let lock = NSLock()
    private var snapshot = CarNowPlaying()
    private var listener: NWListener?
    private var desiredPort: UInt16?
    private var _status: Status = .off
    /// Bounded retries so a listener that got stuck in `.waiting` (e.g. created before Local Network
    /// permission was granted) is recreated until it actually binds.
    private var retryCount = 0

    private init() {
        // iOS tears the listener down in the background; bring it back when we're foregrounded again.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { if let port = self.desiredPort { self.startListener(on: port) } }
        }
    }

    // MARK: Lifecycle

    /// Turns the server on (listening on `port`) or off. Safe to call repeatedly.
    func apply(enabled: Bool, port: UInt16) {
        queue.async {
            self.desiredPort = enabled ? port : nil
            self.retryCount = 0
            if let port = self.desiredPort { self.startListener(on: port) } else { self.stopListener() }
        }
    }

    func status(_ completion: @escaping (Status) -> Void) {
        queue.async { let value = self._status; DispatchQueue.main.async { completion(value) } }
    }

    private func startListener(on port: UInt16) {
        stopListener()
        _status = .starting
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port),
              let listener = try? NWListener(using: params, on: nwPort) else {
            _status = .unavailable
            return
        }
        // Advertising a Bonjour service makes iOS grant local-network access (so incoming LAN
        // connections are accepted) and lets the phone be discovered on the network.
        listener.service = NWListener.Service(name: nil, type: "_waveon._tcp", domain: nil)
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.retryCount = 0
                self._status = .running(port)
            case .waiting:
                // Usually: Local Network permission still resolving, or the port is momentarily busy.
                // Recreate the listener so a fresh one binds once permission is granted.
                self._status = .starting
                self.scheduleRetry(port)
            case .failed:
                self._status = .unavailable
                self.scheduleRetry(port)
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        self.listener = listener
    }

    private func scheduleRetry(_ port: UInt16) {
        guard desiredPort == port, retryCount < 8 else { return }
        retryCount += 1
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.desiredPort == port else { return }
            self.startListener(on: port)
        }
    }

    private func stopListener() {
        listener?.cancel()
        listener = nil
        _status = desiredPort == nil ? .off : .starting
    }

    // MARK: Snapshot (written by the observer on the main actor)

    func update(_ snapshot: CarNowPlaying) {
        lock.lock(); self.snapshot = snapshot; lock.unlock()
    }

    private func currentSnapshot() -> CarNowPlaying {
        lock.lock(); defer { lock.unlock() }; return snapshot
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    /// Reads until the request headers are complete, then routes. Our requests carry no body, so the
    /// first line + headers are all we need.
    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.route(connection, header: buffer.prefix(upTo: headerEnd.lowerBound))
            } else if isComplete || error != nil || buffer.count > 65_536 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private func route(_ connection: NWConnection, header: Data.SubSequence) {
        guard let text = String(data: Data(header), encoding: .utf8),
              let requestLine = text.split(separator: "\r\n").first else {
            connection.cancel(); return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { connection.cancel(); return }
        let method = String(parts[0])
        let path = parts[1].split(separator: "?").first.map(String.init) ?? "/"

        switch (method, path) {
        case ("GET", "/"):
            send(connection, status: "200 OK", contentType: "text/html; charset=utf-8",
                 body: Data(Self.page.utf8))
        case ("GET", "/state"):
            send(connection, status: "200 OK", contentType: "application/json",
                 body: stateJSON())
        case ("POST", "/play"), ("POST", "/pause"), ("POST", "/toggle"),
             ("POST", "/next"), ("POST", "/previous"):
            command(path)
            send(connection, status: "200 OK", contentType: "application/json",
                 body: Data("{\"ok\":true}".utf8))
        default:
            send(connection, status: "404 Not Found", contentType: "text/plain",
                 body: Data("Not found".utf8))
        }
    }

    private func stateJSON() -> Data {
        let snapshot = currentSnapshot()
        // Advance the position by however long ago the snapshot was taken, so the bar stays live
        // between the ~5s progress events.
        var position = snapshot.position
        if snapshot.isPlaying {
            position += Int(Date().timeIntervalSince(snapshot.updatedAt))
            if snapshot.duration > 0 { position = min(position, snapshot.duration) }
        }
        let payload: [String: Any] = [
            "title": snapshot.title,
            "artist": snapshot.artist,
            "artwork": snapshot.artworkURL,
            "isPlaying": snapshot.isPlaying,
            "position": max(position, 0),
            "duration": snapshot.duration,
            "hasTrack": snapshot.hasTrack,
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
    }

    private func command(_ path: String) {
        Task { @MainActor in
            guard let player = AppModel.current?.player else { return }
            switch path {
            case "/play": player.play()
            case "/pause": player.pause()
            case "/toggle": player.togglePlayPause()
            case "/next": _ = player.next()
            case "/previous": _ = player.previous()
            default: break
            }
        }
    }

    private func send(_ connection: NWConnection, status: String, contentType: String, body: Data) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: Local address

    /// The phone's Wi-Fi (en0) IPv4 address, for showing "type this in your browser".
    static func localIPv4() -> String? {
        var address: String?
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            let flags = Int32(interface.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                address = String(cString: host)
            }
        }
        return address
    }
}

/// Mirrors the player's now-playing into the server's snapshot so the web page can read it.
final class CarRemoteObserver: PlaybackEventObserver {
    private let server: CarRemoteServer
    init(server: CarRemoteServer = .shared) { self.server = server }

    private func push(_ song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        server.update(CarNowPlaying(
            title: song.title,
            artist: song.artist,
            artworkURL: song.artworkAt(ArtworkSize.lockScreen) ?? "",
            isPlaying: isPlaying,
            position: Int(max(positionMs, 0) / 1000),
            duration: durationMs > 0 ? Int(durationMs / 1000) : 0,
            updatedAt: Date(),
            hasTrack: true
        ))
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool,
                  previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        push(song, positionMs: 0, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        push(song, positionMs: positionMs, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        push(song, positionMs: positionMs, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playbackDidStop() {
        server.update(CarNowPlaying())
    }
}

extension CarRemoteServer {
    /// The remote page. Landscape now-playing layout, dark, no looping animation — a glance read for a
    /// car. It polls `/state` once a second and POSTs the transport commands.
    static let page = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
    <meta name="theme-color" content="#0a0a0b">
    <title>Waveon Remote</title>
    <style>
      :root { color-scheme: dark; }
      * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
      html, body { height: 100%; margin: 0; }
      body {
        background: #0a0a0b; color: #fff;
        font: 500 16px/1.3 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
        display: flex; align-items: center; justify-content: center;
        padding: 4vmin; user-select: none;
      }
      .card {
        width: min(100%, 1000px); display: grid; gap: 5vmin;
        grid-template-columns: minmax(0, 0.9fr) minmax(0, 1.1fr); align-items: center;
      }
      .art {
        aspect-ratio: 1; width: 100%; border-radius: 20px; background: #1a1a1d;
        object-fit: cover; box-shadow: 0 20px 60px rgba(0,0,0,.5);
      }
      .right { min-width: 0; }
      .label { font-size: 14px; letter-spacing: .04em; text-transform: uppercase; color: #8a8a90; margin: 0 0 10px; }
      .title { font-size: clamp(22px, 4.5vmin, 40px); font-weight: 800; margin: 0; }
      .artist { font-size: clamp(16px, 2.6vmin, 22px); color: #b9b9c0; margin: 6px 0 0; }
      .title, .artist { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .bar { height: 6px; border-radius: 3px; background: #2a2a2e; margin: 7vmin 0 10px; overflow: hidden; }
      .fill { height: 100%; width: 0; background: #fff; }
      .times { display: flex; justify-content: space-between; font-size: 13px; color: #8a8a90; font-variant-numeric: tabular-nums; }
      .controls { display: flex; align-items: center; justify-content: center; gap: 7vmin; margin-top: 6vmin; }
      button {
        appearance: none; border: 0; background: transparent; color: #fff;
        padding: 10px; cursor: pointer; border-radius: 50%;
      }
      button:active { background: rgba(255,255,255,.12); }
      button svg { display: block; width: clamp(34px, 7vmin, 56px); height: clamp(34px, 7vmin, 56px); fill: currentColor; }
      .play svg { width: clamp(52px, 10vmin, 84px); height: clamp(52px, 10vmin, 84px); }
      .idle { opacity: .55; font-size: 18px; text-align: center; }
      @media (max-width: 680px) { .card { grid-template-columns: 1fr; text-align: center; } .art { width: min(62vmin, 320px); margin: 0 auto; } .title,.artist{white-space:normal;} }
    </style>
    </head>
    <body>
      <div class="card" id="card">
        <img class="art" id="art" alt="" hidden>
        <div class="right">
          <p class="label">Waveon \u{00B7} Playing on phone</p>
          <h1 class="title" id="title">Nothing playing</h1>
          <p class="artist" id="artist"></p>
          <div class="bar"><div class="fill" id="fill"></div></div>
          <div class="times"><span id="cur">0:00</span><span id="dur">0:00</span></div>
          <div class="controls">
            <button class="prev" aria-label="Previous" onclick="cmd('previous')"><svg viewBox="0 0 24 24"><path d="M6 6h2v12H6zm3.5 6 8.5 6V6z"/></svg></button>
            <button class="play" id="play" aria-label="Play or pause" onclick="cmd('toggle')"></button>
            <button class="next" aria-label="Next" onclick="cmd('next')"><svg viewBox="0 0 24 24"><path d="M16 6h2v12h-2zm-2 6L5.5 6v12z"/></svg></button>
          </div>
        </div>
      </div>
    <script>
      var PLAY = '<svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg>';
      var PAUSE = '<svg viewBox="0 0 24 24"><path d="M6 5h4v14H6zm8 0h4v14h-4z"/></svg>';
      function fmt(s){ s = Math.max(0, s|0); var m = (s/60)|0; var r = s%60; return m + ':' + (r<10?'0':'') + r; }
      function cmd(name){
        fetch('/' + name, {method:'POST'}).then(refresh).catch(function(){});
      }
      function apply(st){
        var art = document.getElementById('art');
        if (!st.hasTrack){
          document.getElementById('title').textContent = 'Nothing playing';
          document.getElementById('artist').textContent = '';
          art.hidden = true;
          document.getElementById('play').innerHTML = PLAY;
          document.getElementById('fill').style.width = '0';
          document.getElementById('cur').textContent = '0:00';
          document.getElementById('dur').textContent = '0:00';
          return;
        }
        document.getElementById('title').textContent = st.title || '';
        document.getElementById('artist').textContent = st.artist || '';
        if (st.artwork){ if (art.getAttribute('src') !== st.artwork) art.src = st.artwork; art.hidden = false; }
        else { art.hidden = true; }
        document.getElementById('play').innerHTML = st.isPlaying ? PAUSE : PLAY;
        document.getElementById('cur').textContent = fmt(st.position);
        document.getElementById('dur').textContent = st.duration ? fmt(st.duration) : '--:--';
        var pct = st.duration ? Math.min(100, (st.position / st.duration) * 100) : 0;
        document.getElementById('fill').style.width = pct + '%';
      }
      function refresh(){ fetch('/state').then(function(r){return r.json();}).then(apply).catch(function(){}); }
      refresh();
      setInterval(refresh, 1000);
    </script>
    </body>
    </html>
    """
}
