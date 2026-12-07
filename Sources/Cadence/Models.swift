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

    var plays: Int { playCount ?? 0 }
    var addedSortKey: Date { dateAdded ?? .distantPast }
    var lastPlayedSortKey: Date { lastPlayed ?? .distantPast }
    var format: String { url.pathExtension.uppercased() }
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
    case playlist(UUID)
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
