import AVFAudio
import Foundation
import SwiftLAME

/// Transcodes a downloaded track to MP3 for export. Downloads are AAC (`.m4a`) as YouTube serves
/// them; `SwiftLameEncoder` reads the source through `AVAudioFile`, which decodes AAC/FLAC/WAV to PCM,
/// then LAME encodes it to a 320 kbps constant-bitrate MP3.
///
/// This is a re-encode of already-lossy audio, so it is slightly lower quality than the original — it
/// exists only for players/devices that specifically need the `.mp3` extension. It throws if the
/// source codec can't be decoded (e.g. Opus/WebM, which `AVAudioFile` can't open).
public enum MP3Exporter {
    public static func transcode(source: URL, destination: URL) async throws {
        // The encoder's OutputStream opens with append:true, so a stale file would be appended to.
        try? FileManager.default.removeItem(at: destination)
        let encoder = try SwiftLameEncoder(
            sourceUrl: source,
            configuration: LameConfiguration(
                sampleRate: .default,
                bitrateMode: .constant(320),
                quality: .nearBest
            ),
            destinationUrl: destination
        )
        try await encoder.encode(priority: .userInitiated)
    }
}
