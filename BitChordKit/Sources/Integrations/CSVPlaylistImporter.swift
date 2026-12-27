import Foundation

/// Builds a playlist from a CSV exported by Soundiiz / TuneMyMusic / Exportify (and the like):
/// a header row naming at least a Title column, ideally an Artist column too. It produces the very
/// same `SpotifyPlaylistImporter.Playlist` the Spotify importer does, so the rows flow through the
/// identical YouTube Music matcher and playlist creation (`SpotifyImport.run`).
public enum CSVPlaylistImporter {
    public enum ImportError: Error, Equatable {
        case notReadable
        case noRows
    }

    // Header names are normalised (lowercased, spaces/quotes stripped) before matching.
    private static let titleHeaders: Set<String> = [
        "title", "track", "trackname", "song", "songname", "name", "titre", "titel",
    ]
    private static let artistHeaders: Set<String> = [
        "artist", "artists", "artistname", "artistnames", "artistname(s)", "by", "interpret", "artista",
    ]

    /// Parses `data` (UTF-8, falling back to Latin-1) into a playlist named `name`.
    public static func parse(data: Data, name: String) throws -> SpotifyPlaylistImporter.Playlist {
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError.notReadable
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() } // strip UTF-8 BOM
        let rows = parseCSV(text)
        guard !rows.isEmpty else { throw ImportError.noRows }

        let header = rows[0].map(normalize)
        let headerTitleIdx = header.firstIndex { titleHeaders.contains($0) }
        let headerArtistIdx = header.firstIndex { artistHeaders.contains($0) }

        let titleIdx: Int
        let artistIdx: Int?
        let dataRows: [[String]]
        if let headerTitleIdx {
            titleIdx = headerTitleIdx
            artistIdx = headerArtistIdx
            dataRows = Array(rows.dropFirst())
        } else {
            // No recognisable header row: assume column 0 = title, column 1 = artist.
            titleIdx = 0
            artistIdx = rows.contains(where: { $0.count > 1 }) ? 1 : nil
            dataRows = rows
        }

        var tracks: [SpotifyPlaylistImporter.Track] = []
        for row in dataRows {
            guard titleIdx < row.count else { continue }
            let title = row[titleIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            var artist = ""
            if let artistIdx, artistIdx < row.count {
                artist = row[artistIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            tracks.append(.init(title: title, artist: artist))
        }
        guard !tracks.isEmpty else { throw ImportError.noRows }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return SpotifyPlaylistImporter.Playlist(name: trimmed.isEmpty ? "Imported Playlist" : trimmed, tracks: tracks)
    }

    private static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: "\"", with: "")
         .replacingOccurrences(of: " ", with: "")
         .trimmingCharacters(in: .whitespacesAndNewlines)
         .lowercased()
    }

    /// RFC-4180-ish CSV: auto-detects a comma / semicolon / tab delimiter from the first line,
    /// honours "quoted" fields with "" escapes and newlines inside quotes, and tolerates CRLF.
    static func parseCSV(_ text: String) -> [[String]] {
        let delim = detectDelimiter(text)
        var rows: [[String]] = []
        var field = ""
        var record: [String] = []
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        func endField() { record.append(field); field = "" }
        func endRecord() {
            endField()
            if record.contains(where: { !$0.isEmpty }) { rows.append(record) }
            record = []
        }
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 2; continue }
                    inQuotes = false; i += 1; continue
                }
                field.append(c); i += 1; continue
            }
            switch c {
            case "\"": inQuotes = true
            case delim: endField()
            case "\n": endRecord()
            case "\r": break // swallow (CRLF)
            default: field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !record.isEmpty { endRecord() }
        return rows
    }

    private static func detectDelimiter(_ text: String) -> Character {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let candidates: [(Character, Int)] = [
            (",", firstLine.filter { $0 == "," }.count),
            (";", firstLine.filter { $0 == ";" }.count),
            ("\t", firstLine.filter { $0 == "\t" }.count),
        ]
        return candidates.max { $0.1 < $1.1 }?.0 ?? ","
    }

    /// A user-facing line for a failed CSV import.
    public static func message(for error: Error) -> String {
        switch error {
        case ImportError.notReadable:
            return "That file couldn’t be read as text. Export it as a .csv and try again."
        case ImportError.noRows:
            return "No songs found. The CSV needs a Title column (an Artist column helps matching)."
        default:
            return "Couldn’t read that CSV file."
        }
    }
}
