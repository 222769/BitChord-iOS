import Foundation

/// Developer-only: ships the on-device ``DiagnosticLog`` to the HomeCore log sink running on the
/// owner's Ubuntu server (`waveonlog.hxmedia.net`, reachable on LAN / WireGuard only). Gated behind
/// ``AppSettings/uploadDiagnosticLog``; callers check that flag for the automatic triggers, while
/// the manual "Send logs now" button calls ``upload(event:)`` directly.
///
/// The body is the same text the Share Diagnostic Log row exports (already PII-scrubbed as it is
/// written), plus `X-Waveon-*` headers carrying the app version/build and device. Uploads never
/// block the caller and never surface an error to the user — this is a diagnostics convenience.
public enum LogUploader {
    /// The sink. Internal CA HTTPS; LAN/WireGuard only. The matching secret lives on the server at
    /// `~/.config/homecore/waveon_log_token`.
    private static let endpoint = URL(string: "https://waveonlog.hxmedia.net/ingest")!

    /// The token is entered on-device in Developer Options and kept in the Keychain (via the same
    /// store ``AppSettings`` uses), so the owner's homelab secret is never in the repo or the IPA.
    /// Read fresh per upload; empty means logging is off.
    private static let credentials: CredentialStoring = ResilientCredentialStore()
    private static var storedToken: String {
        (try? credentials.string(forKey: AppSettings.CredentialKey.uploadDiagnosticLogToken.rawValue)) ?? ""
    }

    private static let delegate = TrustDelegate()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.allowsConstrainedNetworkAccess = true
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()

    private static let lock = NSLock()
    private static var inFlight = false

    /// Uploads the current log. `event` is a short tag (`launch`, `background`, `manual`) recorded
    /// alongside the upload on the server. No-op when there is nothing to send, or when an upload is
    /// already running (a background trigger racing the manual button).
    public static func upload(event: String) {
        let token = storedToken
        guard !token.isEmpty else { return }
        lock.lock()
        if inFlight { lock.unlock(); return }
        inFlight = true
        lock.unlock()

        func finish() { lock.lock(); inFlight = false; lock.unlock() }

        guard let body = assembleBody() else { finish(); return }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(TrackLog.buildDescription(), forHTTPHeaderField: "X-Waveon-Version")
        request.setValue(TrackLog.deviceDescription(), forHTTPHeaderField: "X-Waveon-Device")
        request.setValue(event, forHTTPHeaderField: "X-Waveon-Event")
        request.httpBody = body

        session.dataTask(with: request) { _, response, error in
            finish()
            if let error {
                TrackLog.w("log-upload", "log upload (\(event)) failed", error: error, about: nil)
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                TrackLog.w("log-upload", "log upload (\(event)) rejected: HTTP \(http.statusCode)", about: nil)
            } else {
                TrackLog.d("log-upload", "log upload (\(event)) sent \(body.count) bytes", about: nil)
            }
        }.resume()
    }

    /// Concatenates every existing diagnostic file (current + rotated + crash report) into one body,
    /// each under a header naming the file. Returns nil when there is nothing on disk.
    private static func assembleBody() -> Data? {
        let urls = DiagnosticLog.shared.existingFileURLs
        guard !urls.isEmpty else { return nil }
        var out = Data()
        for url in urls {
            guard let chunk = try? Data(contentsOf: url), !chunk.isEmpty else { continue }
            out.append(Data("\n----- \(url.lastPathComponent) -----\n".utf8))
            out.append(chunk)
        }
        return out.isEmpty ? nil : out
    }

    /// Trusts the sink's internal-CA certificate for its host only, so the upload works whether or
    /// not the HomeCore root is installed on the device. Scoped to `waveonlog.hxmedia.net`; every
    /// other host falls through to the system's default evaluation.
    private final class TrustDelegate: NSObject, URLSessionDelegate {
        func urlSession(_ session: URLSession,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  challenge.protectionSpace.host == "waveonlog.hxmedia.net",
                  let trust = challenge.protectionSpace.serverTrust else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }
}
