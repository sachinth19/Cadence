import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers

/// The music library: tracks, playlists, folders and bookmarks, saved as JSON in Application Support.
@MainActor
@Observable
final class Library {
    var tracks: [Track] = []
    var playlists: [Playlist] = []
    var folders: [MusicFolder] = []
    var bookmarks: [Bookmark] = []
    var smartPlaylists: [SmartPlaylist] = []
    /// Every counted play, oldest first (kept since 0.12, for Year in Music).
    var history: [PlayEvent] = []
    var importStatus: String?

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var rescanTask: Task<Void, Never>?
    @ObservationIgnored private var isRescanning = false
    @ObservationIgnored private var rescanAgain = false
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    private struct Snapshot: Codable {
        var tracks: [Track]
        var playlists: [Playlist]
        var folders: [MusicFolder]?
        var bookmarks: [Bookmark]?
        var smartPlaylists: [SmartPlaylist]?
        var history: [PlayEvent]?
    }

    init() {
        load()
        if !UserDefaults.standard.bool(forKey: "didAddSmartExamples") {
            UserDefaults.standard.set(true, forKey: "didAddSmartExamples")
            addExampleSmartPlaylists()
        }
        restartWatcher()
        // Pick up anything added or deleted while Cadence was closed.
        Task { await rescanAllFolders() }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    // MARK: Persistence

    func load() {
        guard let data = try? Data(contentsOf: AppPaths.libraryFile),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        tracks = snap.tracks
        playlists = snap.playlists
        folders = snap.folders ?? []
        bookmarks = snap.bookmarks ?? []
        smartPlaylists = snap.smartPlaylists ?? []
        history = snap.history ?? []
    }

    func save() {
        saveTask?.cancel()
        saveTask = nil
        let snap = Snapshot(
            tracks: tracks, playlists: playlists, folders: folders, bookmarks: bookmarks,
            smartPlaylists: smartPlaylists, history: history
        )
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: AppPaths.libraryFile, options: .atomic)
        }
    }

    /// Coalesces frequent small changes (play counts) into one write a second later.
    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    // MARK: Queries

    var tracksByID: [UUID: Track] {
        Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    var defaultOrder: [Track] {
        tracks.sorted(using: [
            KeyPathComparator(\Track.artist),
            KeyPathComparator(\Track.album),
            KeyPathComparator(\Track.trackNumber),
            KeyPathComparator(\Track.title),
        ])
    }

    var albums: [Album] {
        Dictionary(grouping: tracks, by: \.album)
            .map { entry -> Album in
                let artists = Set(entry.value.map(\.artist))
                let sorted = entry.value.sorted { ($0.trackNumber, $0.title) < ($1.trackNumber, $1.title) }
                return Album(
                    name: entry.key,
                    artist: artists.count == 1 ? artists.first! : "Various Artists",
                    tracks: sorted
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var recentlyPlayed: [Track] {
        tracks
            .filter { $0.lastPlayed != nil }
            .sorted { $0.lastPlayedSortKey > $1.lastPlayedSortKey }
            .prefix(100)
            .map { $0 }
    }

    var mostPlayed: [Track] {
        tracks
            .filter { $0.plays > 0 }
            .sorted { ($0.plays, $0.lastPlayedSortKey) > ($1.plays, $1.lastPlayedSortKey) }
            .prefix(100)
            .map { $0 }
    }

    /// Never-played songs first, then the least played.
    var leastPlayed: [Track] {
        tracks
            .sorted { ($0.plays, $0.lastPlayedSortKey) < ($1.plays, $1.lastPlayedSortKey) }
            .prefix(100)
            .map { $0 }
    }

    /// Songs that share a title and artist and are within 2 seconds of each other in length.
    var duplicates: [Track] {
        func key(_ t: Track) -> String {
            let norm = { (s: String) in
                s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            }
            return norm(t.title) + "\u{1F}" + norm(t.artist)
        }
        var result: [Track] = []
        for group in Dictionary(grouping: tracks, by: key).values where group.count > 1 {
            let sorted = group.sorted { $0.duration < $1.duration }
            var cluster: [Track] = [sorted[0]]
            for t in sorted.dropFirst() {
                if t.duration - (cluster.last?.duration ?? 0) <= 2 {
                    cluster.append(t)
                } else {
                    if cluster.count > 1 { result += cluster }
                    cluster = [t]
                }
            }
            if cluster.count > 1 { result += cluster }
        }
        return result.sorted {
            ($0.title.lowercased(), $0.artist.lowercased(), $0.url.path) < ($1.title.lowercased(), $1.artist.lowercased(), $1.url.path)
        }
    }

    var favorites: [Track] {
        tracks.filter(\.isFavorite).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Every singer, with songs credited to several people listed under each of them.
    var artists: [ArtistEntry] {
        var byKey: [String: (name: String, tracks: [Track])] = [:]
        for t in tracks {
            for name in t.artistNames {
                let key = name.lowercased()
                byKey[key, default: (name: name, tracks: [])].tracks.append(t)
            }
        }
        return byKey.values
            .map { entry in
                ArtistEntry(
                    name: entry.name,
                    tracks: entry.tracks.sorted { ($0.album.lowercased(), $0.trackNumber, $0.title) < ($1.album.lowercased(), $1.trackNumber, $1.title) }
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    func tracks(in playlist: Playlist) -> [Track] {
        let map = tracksByID
        return playlist.trackIDs.compactMap { map[$0] }
    }

    // MARK: Import

    func presentAddFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"
        panel.message = "Choose music folders. Each appears under Folders in the sidebar."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await importFiles(from: urls) }
    }

    func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .folder]
        panel.prompt = "Import"
        panel.message = "Choose music files or folders to add to Cadence"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await importFiles(from: urls) }
    }

    /// Adds any new audio files under `urls` to the library and returns the tracks for
    /// all of them (new or already in the library), in folder order.
    @discardableResult
    func importFiles(from urls: [URL]) async -> [Track] {
        rememberFolders(in: urls)
        importStatus = "Scanning…"
        let files = await Task.detached { MetadataReader.collectAudioFiles(in: urls) }.value
        let existing = Set(tracks.map { $0.url.standardizedFileURL.path })
        let newFiles = files.filter { !existing.contains($0.standardizedFileURL.path) }

        var batch: [Track] = []
        let now = Date()
        for (i, file) in newFiles.enumerated() {
            importStatus = "Importing \(i + 1) of \(newFiles.count)…"
            if var track = await MetadataReader.read(file) {
                track.dateAdded = now
                batch.append(track)
            }
            if batch.count >= 50 {
                tracks.append(contentsOf: batch)
                batch.removeAll()
            }
        }
        tracks.append(contentsOf: batch)
        importStatus = nil
        save()

        let byPath = Dictionary(
            tracks.map { ($0.url.standardizedFileURL.path, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return files.compactMap { byPath[$0.standardizedFileURL.path] }
    }

    // MARK: Folders

    func folder(_ id: UUID) -> MusicFolder? { folders.first { $0.id == id } }

    /// Songs inside `folder` (and its subfolders), in file-name order.
    func tracks(in folder: MusicFolder) -> [Track] {
        tracks
            .filter { folder.contains($0) }
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
    }

    /// Picks up new files in the folder and drops songs whose files are gone.
    func rescan(_ folder: MusicFolder) async {
        // An unplugged drive or unmounted share: leave its songs alone until it's back.
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let missing = Set(
            tracks(in: folder)
                .filter { !FileManager.default.fileExists(atPath: $0.url.path) }
                .map(\.id)
        )
        if !missing.isEmpty { removeFromLibrary(missing) }
        await importFiles(from: [folder.url])
    }

    /// Rescans every folder. Requests made while a scan is running are folded into one more pass.
    func rescanAllFolders() async {
        guard !isRescanning else {
            rescanAgain = true
            return
        }
        isRescanning = true
        repeat {
            rescanAgain = false
            for folder in folders { await rescan(folder) }
        } while rescanAgain
        isRescanning = false
    }

    /// Called by the folder watcher; waits for things to settle, then rescans.
    private func scheduleRescan() {
        rescanTask?.cancel()
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.rescanAllFolders()
        }
    }

    private func restartWatcher() {
        watcher = FolderWatcher(paths: folders.map(\.path)) { [weak self] in
            Task { @MainActor in self?.scheduleRescan() }
        }
    }

    /// Removes the folder from the sidebar. Its songs stay in the library unless `removingSongs`.
    func removeFolder(_ id: UUID, removingSongs: Bool) {
        guard let folder = folder(id) else { return }
        folders.removeAll { $0.id == id }
        restartWatcher()
        if removingSongs {
            removeFromLibrary(Set(tracks(in: folder).map(\.id)))
        } else {
            save()
        }
    }

    private func rememberFolders(in urls: [URL]) {
        var known = Set(folders.map(\.path))
        var added = false
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let folder = MusicFolder(url: url.standardizedFileURL)
            if known.insert(folder.path).inserted {
                folders.append(folder)
                added = true
            }
        }
        guard added else { return }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        restartWatcher()
    }

    func removeFromLibrary(_ ids: Set<UUID>) {
        tracks.removeAll { ids.contains($0.id) }
        for i in playlists.indices {
            playlists[i].trackIDs.removeAll { ids.contains($0) }
        }
        bookmarks.removeAll { ids.contains($0.trackID) }
        save()
    }

    // MARK: Backup

    /// Writes playlists, smart playlists, favourites, play counts, history, bookmarks, edits and settings.
    func presentBackupPanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Cadence Backup \(Date().formatted(.iso8601.year().month().day())).json"
        panel.allowedContentTypes = [.json]
        panel.message = "Save a backup of your playlists, favourites, play counts and settings"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try LibraryBackup.make(from: self).encoded()
            try data.write(to: url, options: .atomic)
            importStatus = nil
        } catch {
            presentError("Couldn't save the backup", error)
        }
    }

    func presentRestorePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = "Restore"
        panel.message = "Choose a Cadence backup. Songs are matched by file location."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let backup = try LibraryBackup.decode(Data(contentsOf: url))
                let result = await restore(backup)
                let alert = NSAlert()
                alert.messageText = "Backup restored"
                alert.informativeText = "\(result.matched) of \(result.total) songs matched. Quit and reopen Cadence to apply the restored settings."
                alert.runModal()
            } catch {
                presentError("Couldn't read the backup", error)
            }
        }
    }

    private func presentError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// Merges a backup into the library. Returns how many backed-up songs were found.
    func restore(_ backup: LibraryBackup) async -> (matched: Int, total: Int) {
        let folderURLs = backup.folders.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .filter { url in !folders.contains { $0.path == url.standardizedFileURL.path } }
        if !folderURLs.isEmpty { await importFiles(from: folderURLs) }

        var indexByPath: [String: Int] = [:]
        for (i, t) in tracks.enumerated() { indexByPath[t.url.standardizedFileURL.path] = i }
        func id(_ path: String) -> UUID? { indexByPath[path].map { tracks[$0].id } }

        var matched = 0
        for state in backup.tracks {
            guard let i = indexByPath[state.path] else { continue }
            matched += 1
            tracks[i].title = state.title
            tracks[i].artist = state.artist
            tracks[i].album = state.album
            tracks[i].trackNumber = state.trackNumber
            tracks[i].playCount = max(tracks[i].plays, state.playCount ?? 0)
            if let d = state.lastPlayed { tracks[i].lastPlayed = max(d, tracks[i].lastPlayedSortKey) }
            if let d = state.dateAdded { tracks[i].dateAdded = d }
            if state.favorite == true { tracks[i].favorite = true }
        }

        for p in backup.playlists {
            let ids = p.paths.compactMap(id)
            if let i = playlists.firstIndex(where: { $0.name == p.name }) {
                let existing = Set(playlists[i].trackIDs)
                playlists[i].trackIDs += ids.filter { !existing.contains($0) }
            } else {
                playlists.append(Playlist(name: p.name, trackIDs: ids))
            }
        }
        for smart in backup.smartPlaylists where !smartPlaylists.contains(where: { $0.name == smart.name }) {
            smartPlaylists.append(smart)
        }
        for b in backup.bookmarks {
            guard let tid = id(b.path),
                  !bookmarks.contains(where: { $0.trackID == tid && abs($0.time - b.time) < 1 }) else { continue }
            bookmarks.append(Bookmark(trackID: tid, time: b.time))
        }
        let known = Set(history.map { "\($0.trackID)|\($0.date.timeIntervalSince1970)" })
        let restored = backup.history.compactMap { h -> PlayEvent? in
            guard let tid = id(h.path) else { return nil }
            let e = PlayEvent(trackID: tid, date: h.date)
            return known.contains("\(tid)|\(h.date.timeIntervalSince1970)") ? nil : e
        }
        history = (history + restored).sorted { $0.date < $1.date }

        backup.applySettings()
        save()
        return (matched, backup.tracks.count)
    }

    // MARK: Play history

    func markPlayed(_ id: UUID) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        tracks[i].playCount = tracks[i].plays + 1
        tracks[i].lastPlayed = now
        history.append(PlayEvent(trackID: id, date: now))
        scheduleSave()
    }

    // MARK: Favourites

    func setFavorite(_ ids: Set<UUID>, _ on: Bool) {
        for i in tracks.indices where ids.contains(tracks[i].id) {
            tracks[i].favorite = on
        }
        save()
    }

    func isFavorite(_ id: UUID) -> Bool {
        tracks.first { $0.id == id }?.isFavorite ?? false
    }

    // MARK: Song details

    /// Changes details inside Cadence only; the music files are never rewritten.
    /// nil (or an empty string) leaves a field as it is.
    func updateDetails(
        _ ids: Set<UUID>, title: String?, artist: String?, album: String?, trackNumber: Int?, artwork: Data?
    ) {
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }
        var artKey: String?
        if let artwork {
            artKey = ArtworkCache.store(artwork, id: "custom|\(UUID().uuidString)")
        }
        for i in tracks.indices where ids.contains(tracks[i].id) {
            if let v = clean(title) { tracks[i].title = v }
            if let v = clean(artist) { tracks[i].artist = v }
            if let v = clean(album) { tracks[i].album = v }
            if let v = trackNumber { tracks[i].trackNumber = v }
            if let artKey { tracks[i].artworkKey = artKey }
        }
        save()
    }

    // MARK: Even Volume

    func setLoudness(_ id: UUID, _ value: Float) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[i].loudness = value
        scheduleSave()
    }

    // MARK: Smart playlists

    func smartPlaylist(_ id: UUID) -> SmartPlaylist? { smartPlaylists.first { $0.id == id } }

    func tracks(in smart: SmartPlaylist) -> [Track] {
        let now = Date()
        let rules = smart.rules
        let matched = tracks.filter { t in
            guard !rules.isEmpty else { return true }
            return smart.matchAll ? rules.allSatisfy { $0.matches(t, now: now) } : rules.contains { $0.matches(t, now: now) }
        }
        let sorted = smart.order.sort(matched)
        if let limit = smart.limit, limit > 0 { return Array(sorted.prefix(limit)) }
        return sorted
    }

    @discardableResult
    func createSmartPlaylist(name: String = "New Smart Playlist") -> UUID {
        var candidate = name
        var n = 2
        while smartPlaylists.contains(where: { $0.name == candidate }) {
            candidate = "\(name) \(n)"
            n += 1
        }
        let smart = SmartPlaylist(name: candidate)
        smartPlaylists.append(smart)
        save()
        return smart.id
    }

    func updateSmartPlaylist(_ smart: SmartPlaylist) {
        guard let i = smartPlaylists.firstIndex(where: { $0.id == smart.id }) else { return }
        var s = smart
        s.name = s.name.trimmingCharacters(in: .whitespaces).isEmpty ? smartPlaylists[i].name : s.name
        smartPlaylists[i] = s
        save()
    }

    func deleteSmartPlaylist(_ id: UUID) {
        smartPlaylists.removeAll { $0.id == id }
        save()
    }

    /// Ready-made examples, added once on first use of smart playlists.
    func addExampleSmartPlaylists() {
        guard smartPlaylists.isEmpty else { return }
        smartPlaylists = [
            SmartPlaylist(name: "Added This Month", rules: [SmartRule(field: .dateAdded, op: .inLast, number: 30)], order: .recentlyAdded),
            SmartPlaylist(name: "Not Played in 3 Months", rules: [SmartRule(field: .lastPlayed, op: .notInLast, number: 90)], order: .artist),
            SmartPlaylist(name: "Lossless", rules: [
                SmartRule(field: .format, op: .textIs, text: "FLAC"),
                SmartRule(field: .format, op: .textIs, text: "WAV"),
                SmartRule(field: .format, op: .textIs, text: "AIFF"),
                SmartRule(field: .format, op: .textIs, text: "ALAC"),
            ], matchAll: false, order: .artist),
        ]
        save()
    }

    // MARK: Bookmarks

    func bookmarks(for trackID: UUID) -> [Bookmark] {
        bookmarks.filter { $0.trackID == trackID }.sorted { $0.time < $1.time }
    }

    func addBookmark(trackID: UUID, time: Double) {
        guard !bookmarks.contains(where: { $0.trackID == trackID && abs($0.time - time) < 1 }) else { return }
        bookmarks.append(Bookmark(trackID: trackID, time: time))
        save()
    }

    func removeBookmark(_ id: UUID) {
        bookmarks.removeAll { $0.id == id }
        save()
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(name: String = "New Playlist", trackIDs: [UUID] = []) -> UUID {
        var candidate = name
        var n = 2
        while playlists.contains(where: { $0.name == candidate }) {
            candidate = "\(name) \(n)"
            n += 1
        }
        let playlist = Playlist(name: candidate, trackIDs: trackIDs)
        playlists.append(playlist)
        save()
        return playlist.id
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = trimmed
        save()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func add(_ trackIDs: [UUID], to id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let existing = Set(playlists[i].trackIDs)
        playlists[i].trackIDs.append(contentsOf: trackIDs.filter { !existing.contains($0) })
        save()
    }

    func remove(_ trackIDs: Set<UUID>, from id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].trackIDs.removeAll { trackIDs.contains($0) }
        save()
    }
}

/// Window-level UI state that menu commands also need to reach.
@MainActor
@Observable
final class UIState {
    var selection: SidebarItem? = .songs
    var showQueue = false
    var renamingPlaylistID: UUID?
    var renameText = ""
    private(set) var theme: AppTheme = UIState.initialTheme()
    private(set) var showVisualizer: Bool =
        UserDefaults.standard.object(forKey: "showVisualizer") as? Bool ?? true
    private(set) var accentChoice: AccentChoice =
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: "accent") ?? "") ?? .theme
    /// Smooth wave instead of bars in the small visualizers.
    private(set) var waveVisualizer: Bool = UserDefaults.standard.bool(forKey: "waveVisualizer")
    /// Song whose details are being edited (opens the Edit Details sheet).
    var editingTrackIDs: Set<UUID> = []
    /// Smart playlist open in the rule editor.
    var editingSmartPlaylistID: UUID?
    /// Tint the player bar and mini player with the current cover's colour.
    private(set) var artworkBackground: Bool = UserDefaults.standard.bool(forKey: "artworkBackground")

    func setAccent(_ choice: AccentChoice) {
        accentChoice = choice
        UserDefaults.standard.set(choice.rawValue, forKey: "accent")
    }

    func setArtworkBackground(_ on: Bool) {
        artworkBackground = on
        UserDefaults.standard.set(on, forKey: "artworkBackground")
    }

    /// Retro Deck is the default. Existing installs switch to it once, then keep whatever the user picks.
    nonisolated private static func initialTheme() -> AppTheme {
        let d = UserDefaults.standard
        if !d.bool(forKey: "didApplyRetroDefault") {
            d.set(true, forKey: "didApplyRetroDefault")
            d.set(AppTheme.retro.rawValue, forKey: "theme")
            return .retro
        }
        return AppTheme(rawValue: d.string(forKey: "theme") ?? "") ?? .retro
    }

    func setTheme(_ theme: AppTheme) {
        self.theme = theme
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
    }

    func setWaveVisualizer(_ on: Bool) {
        waveVisualizer = on
        UserDefaults.standard.set(on, forKey: "waveVisualizer")
    }

    func newSmartPlaylist(in library: Library) {
        let id = library.createSmartPlaylist()
        selection = .smartPlaylist(id)
        editingSmartPlaylistID = id
    }

    func setShowVisualizer(_ on: Bool) {
        showVisualizer = on
        UserDefaults.standard.set(on, forKey: "showVisualizer")
    }

    func newPlaylist(in library: Library, with trackIDs: [UUID] = []) {
        let id = library.createPlaylist(trackIDs: trackIDs)
        selection = .playlist(id)
        beginRename(library.playlist(id))
    }

    func beginRename(_ playlist: Playlist?) {
        guard let playlist else { return }
        renameText = playlist.name
        renamingPlaylistID = playlist.id
    }
}

struct ArtistEntry: Identifiable, Hashable {
    var id: String { name.lowercased() }
    let name: String
    let tracks: [Track]

    var artworkKey: String? { tracks.first(where: { $0.artworkKey != nil })?.artworkKey }
    var albumCount: Int { Set(tracks.map(\.album)).count }
}

/// A portable copy of everything Cadence remembers about your music. Songs are matched by path.
struct LibraryBackup: Codable {
    struct TrackState: Codable {
        var path: String
        var title: String
        var artist: String
        var album: String
        var trackNumber: Int
        var playCount: Int?
        var lastPlayed: Date?
        var dateAdded: Date?
        var favorite: Bool?
    }
    struct PlaylistState: Codable {
        var name: String
        var paths: [String]
    }
    struct BookmarkState: Codable {
        var path: String
        var time: Double
    }
    struct PlayState: Codable {
        var path: String
        var date: Date
    }

    var format = "cadence-backup"
    var version = 1
    var created = Date()
    var folders: [String]
    var tracks: [TrackState]
    var playlists: [PlaylistState]
    var smartPlaylists: [SmartPlaylist]
    var bookmarks: [BookmarkState]
    var history: [PlayState]
    /// Settings (equalizer, theme, playback) as a property list.
    var settings: Data?

    static let settingPrefixes = [
        "eq.", "theme", "accent", "artworkBackground", "showVisualizer", "waveVisualizer",
        "volume", "rate", "balance", "limiter", "shuffle", "repeat", "playback.", "radio.", "lyrics.",
    ]

    @MainActor
    static func make(from library: Library) -> LibraryBackup {
        let byID = library.tracksByID
        func path(_ id: UUID) -> String? { byID[id]?.url.standardizedFileURL.path }
        let all = UserDefaults.standard.dictionaryRepresentation()
        let chosen = all.filter { key, _ in settingPrefixes.contains { key.hasPrefix($0) } }
        let settings = try? PropertyListSerialization.data(fromPropertyList: chosen, format: .binary, options: 0)
        return LibraryBackup(
            folders: library.folders.map(\.path),
            tracks: library.tracks.map {
                TrackState(
                    path: $0.url.standardizedFileURL.path, title: $0.title, artist: $0.artist, album: $0.album,
                    trackNumber: $0.trackNumber, playCount: $0.playCount, lastPlayed: $0.lastPlayed,
                    dateAdded: $0.dateAdded, favorite: $0.favorite
                )
            },
            playlists: library.playlists.map { PlaylistState(name: $0.name, paths: $0.trackIDs.compactMap(path)) },
            smartPlaylists: library.smartPlaylists,
            bookmarks: library.bookmarks.compactMap { b in path(b.trackID).map { BookmarkState(path: $0, time: b.time) } },
            history: library.history.compactMap { h in path(h.trackID).map { PlayState(path: $0, date: h.date) } },
            settings: settings
        )
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> LibraryBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LibraryBackup.self, from: data)
        guard backup.format == "cadence-backup" else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return backup
    }

    func applySettings() {
        guard let settings,
              let dict = try? PropertyListSerialization.propertyList(from: settings, format: nil) as? [String: Any] else { return }
        let d = UserDefaults.standard
        for (key, value) in dict where Self.settingPrefixes.contains(where: { key.hasPrefix($0) }) {
            d.set(value, forKey: key)
        }
    }
}
