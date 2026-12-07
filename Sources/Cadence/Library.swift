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
    }

    init() {
        load()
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
    }

    func save() {
        saveTask?.cancel()
        saveTask = nil
        let snap = Snapshot(tracks: tracks, playlists: playlists, folders: folders, bookmarks: bookmarks)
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

    // MARK: Play history

    func markPlayed(_ id: UUID) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[i].playCount = tracks[i].plays + 1
        tracks[i].lastPlayed = Date()
        scheduleSave()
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
