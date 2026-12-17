import AVFoundation
import AppKit
import Observation
import UniformTypeIdentifiers

/// A word of a line: characters `start..<end` of the line's text, sung at `time` seconds.
struct LyricWord: Hashable {
    let time: Double
    let start: Int
    let end: Int
}

struct LyricLine: Identifiable, Hashable {
    let id: Int
    /// Start time in seconds; nil for unsynced lyrics.
    let time: Double?
    let text: String
    /// Word times, when the lyrics have them ("<00:12.34>word").
    var words: [LyricWord] = []
}

struct Lyrics: Equatable {
    var lines: [LyricLine]
    var synced: Bool { lines.contains { $0.time != nil } }
    var hasWordTimes: Bool { lines.contains { !$0.words.isEmpty } }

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

    /// Every time moved by `seconds` (positive = later).
    func shifted(by seconds: Double) -> Lyrics {
        guard seconds != 0 else { return self }
        return Lyrics(lines: lines.map { line in
            LyricLine(
                id: line.id,
                time: line.time.map { max(0, $0 + seconds) },
                text: line.text,
                words: line.words.map { LyricWord(time: max(0, $0.time + seconds), start: $0.start, end: $0.end) }
            )
        })
    }
}

enum LyricsSource: String {
    case chosen = "Chosen file"
    case file = "File next to the song"
    case tags = "Song tags"
    case online = "LRCLIB"
}

// MARK: - Store

/// The lyrics of the song that's playing, shared by every window.
///
/// Looks in order for: a file chosen in Cadence, a .lrc file beside the song, the song's tags,
/// then (if allowed) LRCLIB. Found lyrics are saved so they're only looked up once.
@MainActor
@Observable
final class LyricsStore {
    private(set) var trackID: UUID?
    /// Lyrics with the song's timing correction already applied.
    private(set) var lyrics: Lyrics?
    private(set) var source: LyricsSource?
    private(set) var searching = false
    /// Seconds added to every time for the current song.
    private(set) var delay: Double = 0
    private(set) var searchOnline: Bool
    @ObservationIgnored private var raw: Lyrics?
    @ObservationIgnored private var track: Track?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    nonisolated static let folder: URL = {
        let dir = AppPaths.support.appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Days before a song that wasn't found online is looked up again.
    private static let retryDays = 7.0

    init() {
        searchOnline = UserDefaults.standard.object(forKey: "lyrics.online") as? Bool ?? true
    }

    func setSearchOnline(_ on: Bool) {
        searchOnline = on
        UserDefaults.standard.set(on, forKey: "lyrics.online")
        if on, lyrics == nil, let track { show(track) }
    }

    /// The line being sung at `time`, as text.
    func line(at time: Double) -> String? {
        guard let lyrics, let i = lyrics.currentIndex(at: time) else { return nil }
        let text = lyrics.lines[i].text
        return text.isEmpty ? nil : text
    }

    // MARK: Loading

    /// Called whenever the current song changes.
    func show(_ track: Track?) {
        loadTask?.cancel()
        self.track = track
        trackID = track?.id
        raw = nil
        lyrics = nil
        source = nil
        searching = false
        guard let track else { return }
        delay = Self.savedDelay(for: track.id)
        let online = searchOnline
        loadTask = Task {
            if let local = await Self.loadLocal(track) {
                guard !Task.isCancelled else { return }
                apply(local.0, from: local.1, for: track.id)
                return
            }
            guard online, !Task.isCancelled, Self.shouldSearch(track) else { return }
            searching = true
            let text = await Task.detached(priority: .utility) { try? LyricsSearch.find(track) }.value
            guard !Task.isCancelled, trackID == track.id else { return }
            searching = false
            Self.saveOnline(text ?? nil, for: track.id)
            if let text = text ?? nil, let found = Self.parse(text) { apply(found, from: .online, for: track.id) }
        }
    }

    /// Looks the current song up online now, even if it wasn't found before.
    func searchAgain() {
        guard let track else { return }
        try? FileManager.default.removeItem(at: Self.onlineFile(track.id))
        let wasOn = searchOnline
        searchOnline = true
        show(track)
        searchOnline = wasOn
    }

    func reload() { show(track) }

    private func apply(_ found: Lyrics, from: LyricsSource, for id: UUID) {
        guard trackID == id else { return }
        raw = found
        source = from
        lyrics = found.shifted(by: delay)
    }

    // MARK: Timing

    /// Moves the lyrics later (positive) or earlier (negative) for this song.
    func nudge(by seconds: Double) {
        setDelay(((delay + seconds) * 10).rounded() / 10)
    }

    func setDelay(_ seconds: Double) {
        guard let id = trackID else { return }
        delay = min(max(seconds, -30), 30)
        var all = UserDefaults.standard.dictionary(forKey: "lyrics.delays") as? [String: Double] ?? [:]
        all[id.uuidString] = delay == 0 ? nil : delay
        UserDefaults.standard.set(all, forKey: "lyrics.delays")
        lyrics = raw?.shifted(by: delay)
    }

    private static func savedDelay(for id: UUID) -> Double {
        (UserDefaults.standard.dictionary(forKey: "lyrics.delays") as? [String: Double])?[id.uuidString] ?? 0
    }

    // MARK: Choosing a file

    /// Copies a chosen .lrc or .txt file into Cadence for the current song.
    func chooseFile() {
        guard let track else { return }
        let panel = NSOpenPanel()
        var types: [UTType] = [.plainText, .text]
        if let lrc = UTType(filenameExtension: "lrc") { types.insert(lrc, at: 0) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Lyrics"
        panel.message = "Choose a .lrc (synced) or .txt lyrics file for \u{201C}\(track.title)\u{201D}"
        guard panel.runModal() == .OK, let url = panel.url, let text = Self.readText(url) else { return }
        try? text.write(to: Self.chosenFile(track.id), atomically: true, encoding: .utf8)
        show(track)
    }

    /// Forgets chosen and downloaded lyrics for the current song.
    func removeSaved() {
        guard let track else { return }
        try? FileManager.default.removeItem(at: Self.chosenFile(track.id))
        try? FileManager.default.removeItem(at: Self.onlineFile(track.id))
        show(track)
    }

    // MARK: Files

    nonisolated private static func chosenFile(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".lrc") }
    /// Lyrics found online. An empty file means "not found", remembered for a few days.
    nonisolated private static func onlineFile(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".online.lrc") }

    private static func shouldSearch(_ track: Track) -> Bool {
        let url = onlineFile(track.id)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return true }
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        let date = attrs[.modificationDate] as? Date ?? .distantPast
        return size > 0 || Date().timeIntervalSince(date) > retryDays * 86_400
    }

    private static func saveOnline(_ text: String?, for id: UUID) {
        try? (text ?? "").write(to: onlineFile(id), atomically: true, encoding: .utf8)
    }

    nonisolated private static func loadLocal(_ track: Track) async -> (Lyrics, LyricsSource)? {
        let candidates: [(URL, LyricsSource)] = [
            (folder.appendingPathComponent(track.id.uuidString + ".lrc"), .chosen),
            (track.url.deletingPathExtension().appendingPathExtension("lrc"), .file),
            (track.url.deletingPathExtension().appendingPathExtension("LRC"), .file),
            (folder.appendingPathComponent(track.id.uuidString + ".online.lrc"), .online),
        ]
        for (url, source) in candidates where source != .online {
            if let text = readText(url), let lyrics = parse(text) { return (lyrics, source) }
        }
        if let lyrics = await embedded(in: track.url) { return (lyrics, .tags) }
        if let last = candidates.last, let text = readText(last.0), let lyrics = parse(text) { return (lyrics, .online) }
        return nil
    }

    nonisolated private static func readText(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path), let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    nonisolated private static func embedded(in url: URL) async -> Lyrics? {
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

    // MARK: Parsing

    /// Reads LRC ("[01:23.45]words", with optional "<01:23.80>" word times) or plain text.
    nonisolated static func parse(_ text: String) -> Lyrics? {
        var timed: [(Double, String, [LyricWord])] = []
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
            let (words, wordTimes) = parseWords(String(line))
            if !times.isEmpty {
                // Word times only fit a line that is sung once.
                for t in times { timed.append((t, words, times.count == 1 ? wordTimes : [])) }
            } else if !isTag {
                plain.append(words)
            }
        }

        if !timed.isEmpty {
            let lines = timed
                .sorted { $0.0 < $1.0 }
                .enumerated()
                .map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1, words: $0.element.2) }
            // LRC's offset is how much earlier the lyrics should show.
            return Lyrics(lines: lines).shifted(by: -offset)
        }
        while plain.first?.isEmpty == true { plain.removeFirst() }
        while plain.last?.isEmpty == true { plain.removeLast() }
        guard !plain.isEmpty else { return nil }
        return Lyrics(lines: plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) })
    }

    /// Splits "<00:01.00>Hello <00:01.50>world" into "Hello world" and the time of each word.
    nonisolated private static func parseWords(_ text: String) -> (String, [LyricWord]) {
        guard text.contains("<") else { return (text.trimmingCharacters(in: .whitespaces), []) }
        var out = ""
        var words: [LyricWord] = []
        var rest = Substring(text)
        var pendingTime: Double?
        while !rest.isEmpty {
            if rest.hasPrefix("<"), let close = rest.firstIndex(of: ">"),
               let t = timestamp(rest[rest.index(after: rest.startIndex)..<close]) {
                pendingTime = t
                rest = rest[rest.index(after: close)...]
                continue
            }
            let next = rest.firstIndex(of: "<") ?? rest.endIndex
            var chunk = String(rest[..<next])
            rest = rest[next...]
            if next == rest.startIndex, chunk.isEmpty {
                // A "<" that isn't a time: keep it as text.
                chunk = String(rest.prefix(1))
                rest = rest.dropFirst()
            }
            let trimmed = chunk.trimmingCharacters(in: .whitespaces)
            if let t = pendingTime, !trimmed.isEmpty {
                if !out.isEmpty, !out.hasSuffix(" "), chunk.hasPrefix(" ") { out += " " }
                let start = out.count
                out += trimmed
                words.append(LyricWord(time: t, start: start, end: out.count))
                if chunk.hasSuffix(" ") { out += " " }
                pendingTime = nil
            } else {
                out += chunk
            }
        }
        return (out.trimmingCharacters(in: .whitespaces), words)
    }

    /// "01:23.45", "1:23" or "01:23:45" (minutes, seconds, hundredths).
    nonisolated private static func timestamp(_ s: Substring) -> Double? {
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

// MARK: - LRCLIB

/// Looks songs up on LRCLIB, a free lyrics database. Only the title and artist are sent.
enum LyricsSearch {
    private struct Found: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    /// The lyrics as the text of an LRC file, or nil if LRCLIB doesn't have the song. Blocking.
    static func find(_ track: Track) throws -> String? {
        let artists = Track.splitArtists(track.artist).filter { $0 != "Unknown Artist" }
        let title = cleanTitle(track.title, artists: artists)
        if let first = artists.first,
           let text = pick(try request(["track_name": title, "artist_name": first]), title: title, artists: artists, duration: track.duration) {
            return text
        }
        return pick(try request(["track_name": title]), title: title, artists: artists, duration: track.duration)
    }

    private static func request(_ query: [String: String]) throws -> [Found] {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        request.setValue("Cadence-macOS (https://github.com/sachinth19/Cadence)", forHTTPHeaderField: "User-Agent")
        let (data, code) = try blockingFetch(request)
        if code == 404 { return [] }
        guard code == 200 else { throw URLError(.badServerResponse) }
        return (try? JSONDecoder().decode([Found].self, from: data)) ?? []
    }

    /// The lyrics that belong to the song. Times are only trusted when the length matches closely.
    private static func pick(_ results: [Found], title: String, artists: [String], duration: Double) -> String? {
        let wantedTitle = normal(title)
        let wantedArtists = artists.map(normal).filter { !$0.isEmpty }
        let matches = results.filter { r in
            let found = normal(r.trackName ?? "")
            let foundArtist = normal(r.artistName ?? "")
            let sameArtist = wantedArtists.contains { foundArtist.contains($0) || (foundArtist.count > 2 && $0.contains(foundArtist)) }
            let sameTitle = found == wantedTitle
            let similarTitle = wantedTitle.count > 3 && found.count > 3 && (wantedTitle.contains(found) || found.contains(wantedTitle))
            // Two songs can share a title, so without the artist the length has to agree too.
            return (sameArtist && (sameTitle || similarTitle)) || (sameTitle && abs((r.duration ?? 0) - duration) <= 2)
        }
        .sorted { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
        if let synced = matches.first(where: { !($0.syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && abs(($0.duration ?? 0) - duration) <= 3 }) {
            return synced.syncedLyrics
        }
        return matches.first(where: { !($0.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && abs(($0.duration ?? 0) - duration) <= 20 })?.plainLyrics
    }

    /// Letters and digits only, so punctuation differences don't matter.
    private static func normal(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// A title without what downloads often add: "(From …)", "[320kbps]", website names, the artist.
    static func cleanTitle(_ title: String, artists: [String]) -> String {
        var text = title.replacingOccurrences(of: "_", with: " ")
        text = text.replacingOccurrences(of: #"\s*[(\[{][^)\]}]*[)\]}]"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^\d{1,3}\s*[.\-)]\s+"#, with: "", options: .regularExpression)
        let parts = text.components(separatedBy: " - ").flatMap { $0.components(separatedBy: " | ") }.flatMap { $0.components(separatedBy: " – ") }
            .map {
                $0.replacingOccurrences(of: #"(?i)(?:www\.)?\w[\w-]*\.(?:com|net|in|org|info|co|me|fm|se)\b"#, with: " ", options: .regularExpression)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -|"))
            }
            .filter { part in !part.isEmpty && !artists.contains { $0.caseInsensitiveCompare(part) == .orderedSame } }
        return parts.first ?? title.trimmingCharacters(in: .whitespaces)
    }
}

/// A plain blocking HTTP GET for code that already runs off the main thread.
func blockingFetch(_ request: URLRequest) throws -> (Data, Int) {
    let semaphore = DispatchSemaphore(value: 0)
    var result: (Data, Int)?
    var failure: Error?
    URLSession.shared.dataTask(with: request) { data, response, error in
        if let error { failure = error } else {
            result = (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        semaphore.signal()
    }.resume()
    semaphore.wait()
    if let failure { throw failure }
    return result ?? (Data(), 0)
}
