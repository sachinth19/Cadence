import AVFoundation
import AppKit
import UniformTypeIdentifiers

struct LyricLine: Identifiable, Hashable {
    let id: Int
    /// Start time in seconds; nil for unsynced lyrics.
    let time: Double?
    let text: String
}

struct Lyrics: Equatable {
    var lines: [LyricLine]
    var synced: Bool { lines.contains { $0.time != nil } }

    /// The line being sung at `time`.
    func currentIndex(at time: Double) -> Int? {
        guard synced else { return nil }
        var found: Int?
        for (i, line) in lines.enumerated() {
            guard let t = line.time else { continue }
            if t <= time + 0.15 { found = i } else { break }
        }
        return found
    }
}

/// Finds lyrics for a song: a file chosen in Cadence, a .lrc file beside the song,
/// or lyrics stored in the song's tags.
enum LyricsLoader {
    private static let folder: URL = {
        let dir = AppPaths.support.appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func savedFile(for trackID: UUID) -> URL {
        folder.appendingPathComponent(trackID.uuidString + ".lrc")
    }

    static func load(for track: Track) async -> Lyrics? {
        let candidates = [
            savedFile(for: track.id),
            track.url.deletingPathExtension().appendingPathExtension("lrc"),
            track.url.deletingPathExtension().appendingPathExtension("LRC"),
        ]
        for url in candidates {
            if let text = readText(url), let lyrics = parse(text) { return lyrics }
        }
        return await embedded(in: track.url)
    }

    /// Copies a chosen .lrc or .txt file into Cadence for this song.
    @MainActor
    static func presentChooser(for track: Track) -> Bool {
        let panel = NSOpenPanel()
        var types: [UTType] = [.plainText, .text]
        if let lrc = UTType(filenameExtension: "lrc") { types.insert(lrc, at: 0) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Lyrics"
        panel.message = "Choose a .lrc (synced) or .txt lyrics file for \u{201C}\(track.title)\u{201D}"
        guard panel.runModal() == .OK, let url = panel.url, let text = readText(url) else { return false }
        do {
            try text.write(to: savedFile(for: track.id), atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    static func removeSaved(for trackID: UUID) {
        try? FileManager.default.removeItem(at: savedFile(for: trackID))
    }

    private static func readText(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path), let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func embedded(in url: URL) async -> Lyrics? {
        let asset = AVURLAsset(url: url)
        if let text = try? await asset.load(.lyrics), let lyrics = parse(text) { return lyrics }
        guard let items = try? await asset.load(.metadata) else { return nil }
        for item in items {
            let id = item.identifier?.rawValue.lowercased() ?? ""
            let key = (item.key as? String)?.lowercased() ?? ""
            guard id.contains("lyric") || key.contains("lyric") || id.hasSuffix("uslt") || id.hasSuffix("sylt") else { continue }
            if let text = try? await item.load(.stringValue), let lyrics = parse(text) { return lyrics }
        }
        return nil
    }

    /// Reads LRC ("[01:23.45]words") or plain text.
    static func parse(_ text: String) -> Lyrics? {
        var timed: [(Double, String)] = []
        var plain: [String] = []
        var offset = 0.0

        for raw in text.components(separatedBy: .newlines) {
            var line = Substring(raw.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []
            var isTag = false
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let inside = line[line.index(after: line.startIndex)..<close]
                if let t = timestamp(inside) {
                    times.append(t)
                } else if inside.lowercased().hasPrefix("offset:") {
                    offset = (Double(inside.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0) / 1000
                    isTag = true
                } else if inside.contains(":") {
                    isTag = true
                } else {
                    break
                }
                line = line[line.index(after: close)...]
            }
            let words = line.trimmingCharacters(in: .whitespaces)
            if !times.isEmpty {
                for t in times { timed.append((t, words)) }
            } else if !isTag {
                plain.append(words)
            }
        }

        if !timed.isEmpty {
            let lines = timed
                .sorted { $0.0 < $1.0 }
                .enumerated()
                .map { LyricLine(id: $0.offset, time: max(0, $0.element.0 - offset), text: $0.element.1) }
            return Lyrics(lines: lines)
        }
        while plain.first?.isEmpty == true { plain.removeFirst() }
        while plain.last?.isEmpty == true { plain.removeLast() }
        guard !plain.isEmpty else { return nil }
        return Lyrics(lines: plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) })
    }

    /// "01:23.45", "1:23" or "01:23:45" (minutes, seconds, hundredths).
    private static func timestamp(_ s: Substring) -> Double? {
        let parts = s.split(separator: ":")
        guard parts.count >= 2, let minutes = Double(parts[0]) else { return nil }
        if parts.count == 2 {
            guard let seconds = Double(parts[1]) else { return nil }
            return minutes * 60 + seconds
        }
        guard let seconds = Double(parts[1]), let hundredths = Double(parts[2]) else { return nil }
        return minutes * 60 + seconds + hundredths / 100
    }
}
