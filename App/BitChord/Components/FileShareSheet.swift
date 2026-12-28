import SwiftUI
import UIKit

/// A file prepared for export, keyed for `.sheet(item:)`.
struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// Wraps `UIActivityViewController` so a prepared file can be handed to the iOS share sheet
/// ("Save to Files", AirDrop, other apps). Used to export a downloaded track out of Waveon.
struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum ExportFilePrep {
    /// Copies `source` into a temporary file named after the song, so the share sheet offers a
    /// readable "Artist - Title.ext" instead of the on-disk hash. Falls back to the source itself.
    static func prepare(source: URL, title: String, artist: String) -> ExportFile {
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension
        let dest = temporaryURL(title: title, artist: artist, ext: ext)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: source, to: dest)
            return ExportFile(url: dest)
        } catch {
            return ExportFile(url: source)
        }
    }

    /// A temp-directory URL named "Artist - Title.ext" for an export.
    static func temporaryURL(title: String, artist: String, ext: String) -> URL {
        let base = [artist, title].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " - ")
        let safe = sanitized(base.isEmpty ? "Waveon track" : base)
        return FileManager.default.temporaryDirectory.appending(path: "\(safe).\(ext)")
    }

    /// Strips characters that don't belong in a filename and trims length.
    static func sanitized(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = name.components(separatedBy: bad).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(120))
    }
}
