import Foundation

struct Track: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var url: URL
    var title: String
    var artist: String
    var album: String
    var trackNumber: Int
    var duration: Double
    var artworkKey: String?
    // Added in 0.10; optional so older library files still load.
    var playCount: Int?
    var lastPlayed: Date?
    var dateAdded: Date?
    // Added in 0.12.
    var favorite: Bool?
    /// Average loudness of the whole song in dBFS, measured for Even Volume.
    var loudness: Float?

    var plays: Int { playCount ?? 0 }
    var isFavorite: Bool { favorite ?? false }
    var favoriteSortKey: Int { isFavorite ? 1 : 0 }
    /// Each singer on the song: "A/B feat. C" gives A, B and C.
    var artistNames: [String] { Track.splitArtists(artist) }
    var addedSortKey: Date { dateAdded ?? .distantPast }
    var lastPlayedSortKey: Date { lastPlayed ?? .distantPast }
    var format: String { url.pathExtension.uppercased() }

    static func splitArtists(_ text: String) -> [String] {
        var s = text
        for sep in [" featuring ", " feat. ", " feat ", " ft. ", " ft ", " & ", ", ", ",", "/", ";"] {
            s = s.replacingOccurrences(of: sep, with: "\u{1F}", options: .caseInsensitive)
        }
        var seen = Set<String>()
        var out: [String] = []
        for part in s.split(separator: "\u{1F}") {
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            out.append(name)
        }
        return out.isEmpty ? [text] : out
    }
}

/// One counted play, for Year in Music.
struct PlayEvent: Codable, Hashable {
    var trackID: UUID
    var date: Date
}

// MARK: - Smart playlists

enum SmartField: String, Codable, CaseIterable, Identifiable {
    case title, artist, album, format, plays, duration, dateAdded, lastPlayed, favorite
    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .format: return "Format"
        case .plays: return "Plays"
        case .duration: return "Length (minutes)"
        case .dateAdded: return "Date Added"
        case .lastPlayed: return "Last Played"
        case .favorite: return "Favourite"
        }
    }

    var ops: [SmartOp] {
        switch self {
        case .title, .artist, .album, .format: return [.contains, .notContains, .textIs, .textIsNot, .beginsWith]
        case .plays, .duration: return [.greaterThan, .lessThan, .equals]
        case .dateAdded, .lastPlayed: return [.inLast, .notInLast]
        case .favorite: return [.isTrue, .isFalse]
        }
    }

    var usesText: Bool { [.title, .artist, .album, .format].contains(self) }
    var usesNumber: Bool { [.plays, .duration, .dateAdded, .lastPlayed].contains(self) }
}

enum SmartOp: String, Codable, CaseIterable, Identifiable {
    case contains, notContains, textIs, textIsNot, beginsWith, greaterThan, lessThan, equals, inLast, notInLast, isTrue, isFalse
    var id: String { rawValue }

    var title: String {
        switch self {
        case .contains: return "contains"
        case .notContains: return "does not contain"
        case .textIs: return "is"
        case .textIsNot: return "is not"
        case .beginsWith: return "begins with"
        case .greaterThan: return "is more than"
        case .lessThan: return "is less than"
        case .equals: return "is exactly"
        case .inLast: return "is in the last (days)"
        case .notInLast: return "is not in the last (days)"
        case .isTrue: return "is on"
        case .isFalse: return "is off"
        }
    }
}

struct SmartRule: Identifiable, Codable, Hashable {
    var id = UUID()
    var field: SmartField = .artist
    var op: SmartOp = .contains
    var text = ""
    var number: Double = 0

    func matches(_ t: Track, now: Date) -> Bool {
        func textMatch(_ value: String) -> Bool {
            let q = text.trimmingCharacters(in: .whitespaces)
            switch op {
            case .contains: return q.isEmpty || value.localizedCaseInsensitiveContains(q)
            case .notContains: return q.isEmpty || !value.localizedCaseInsensitiveContains(q)
            case .textIs: return value.compare(q, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            case .textIsNot: return value.compare(q, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
            case .beginsWith: return value.lowercased().hasPrefix(q.lowercased())
            default: return true
            }
        }
        func numberMatch(_ value: Double) -> Bool {
            switch op {
            case .greaterThan: return value > number
            case .lessThan: return value < number
            case .equals: return abs(value - number) < 0.5
            default: return true
            }
        }
        func dateMatch(_ date: Date?) -> Bool {
            let cutoff = now.addingTimeInterval(-max(number, 0) * 86_400)
            switch op {
            case .inLast: return date.map { $0 >= cutoff } ?? false
            case .notInLast: return date.map { $0 < cutoff } ?? true
            default: return true
            }
        }
        switch field {
        case .title: return textMatch(t.title)
        case .artist: return textMatch(t.artist)
        case .album: return textMatch(t.album)
        case .format: return textMatch(t.format)
        case .plays: return numberMatch(Double(t.plays))
        case .duration: return numberMatch(t.duration / 60)
        case .dateAdded: return dateMatch(t.dateAdded)
        case .lastPlayed: return dateMatch(t.lastPlayed)
        case .favorite: return op == .isTrue ? t.isFavorite : !t.isFavorite
        }
    }
}

enum SmartOrder: String, Codable, CaseIterable, Identifiable {
    case artist, title, mostPlayed, leastPlayed, recentlyAdded, recentlyPlayed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .artist: return "Artist"
        case .title: return "Title"
        case .mostPlayed: return "Most Played"
        case .leastPlayed: return "Least Played"
        case .recentlyAdded: return "Recently Added"
        case .recentlyPlayed: return "Recently Played"
        }
    }

    func sort(_ tracks: [Track]) -> [Track] {
        switch self {
        case .artist:
            return tracks.sorted { ($0.artist.lowercased(), $0.album.lowercased(), $0.trackNumber) < ($1.artist.lowercased(), $1.album.lowercased(), $1.trackNumber) }
        case .title:
            return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .mostPlayed:
            return tracks.sorted { ($0.plays, $0.lastPlayedSortKey) > ($1.plays, $1.lastPlayedSortKey) }
        case .leastPlayed:
            return tracks.sorted { ($0.plays, $0.lastPlayedSortKey) < ($1.plays, $1.lastPlayedSortKey) }
        case .recentlyAdded:
            return tracks.sorted { $0.addedSortKey > $1.addedSortKey }
        case .recentlyPlayed:
            return tracks.sorted { $0.lastPlayedSortKey > $1.lastPlayedSortKey }
        }
    }
}

struct SmartPlaylist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var rules: [SmartRule] = [SmartRule()]
    /// true: every rule must match. false: any rule.
    var matchAll = true
    var order: SmartOrder = .artist
    /// Keep only this many songs (nil = no limit).
    var limit: Int?
}

/// A saved position in a song.
struct Bookmark: Identifiable, Codable, Hashable {
    var id = UUID()
    var trackID: UUID
    var time: Double
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var trackIDs: [UUID] = []
}

/// A folder the user imported. Its songs are every library track stored inside it.
struct MusicFolder: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var url: URL

    var name: String { url.lastPathComponent }
    var path: String { url.standardizedFileURL.path }

    func contains(_ track: Track) -> Bool {
        track.url.standardizedFileURL.path.hasPrefix(path + "/")
    }
}

struct Album: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let artist: String
    let tracks: [Track]

    var artworkKey: String? { tracks.first(where: { $0.artworkKey != nil })?.artworkKey }
    var totalDuration: Double { tracks.reduce(0) { $0 + $1.duration } }
}

enum RepeatMode: String, Codable, CaseIterable {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var symbol: String { self == .one ? "repeat.1" : "repeat" }
}

enum SidebarItem: Hashable {
    case songs
    case albums
    case recentlyPlayed
    case mostPlayed
    case leastPlayed
    case duplicates
    case artists
    case favorites
    case yearInMusic
    case radio
    case playlist(UUID)
    case smartPlaylist(UUID)
    case folder(UUID)
}

enum AppPaths {
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cadence", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    static let artwork: URL = {
        let dir = support.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var libraryFile: URL { support.appendingPathComponent("library.json") }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

extension Array where Element == Track {
    func matching(_ query: String) -> [Track] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return self }
        return filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.artist.localizedCaseInsensitiveContains(q)
                || $0.album.localizedCaseInsensitiveContains(q)
        }
    }
}
