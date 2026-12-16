import SwiftUI
import AppKit

// MARK: - Songs

struct SongsView: View {
    let search: String
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal
    @State private var format = ""   // "" = all formats

    var body: some View {
        if library.tracks.isEmpty {
            EmptyLibraryView()
        } else {
            let formats = Array(Set(library.tracks.map(\.format))).sorted()
            let tracks = library.tracks.matching(search).filter { format.isEmpty || $0.format == format }
            VStack(spacing: 0) {
                if formats.count > 1 {
                    HStack(spacing: 8) {
                        Text(pal.isRetro ? "FORMAT" : "Format")
                            .font(.caption)
                            .foregroundStyle(pal.secondaryText)
                        Picker("Format", selection: $format) {
                            Text("All").tag("")
                            ForEach(formats, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                        Text("\(tracks.count) songs")
                            .font(.caption)
                            .foregroundStyle(pal.secondaryText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                TrackTable(
                    tracks: tracks,
                    defaultSort: [
                        KeyPathComparator(\Track.artist),
                        KeyPathComparator(\Track.album),
                        KeyPathComparator(\Track.trackNumber),
                        KeyPathComparator(\Track.title),
                    ]
                )
            }
            .navigationTitle("Songs")
            .navigationSubtitle("\(tracks.count) songs")
        }
    }
}

// MARK: - Smart lists

/// Recently Played, Most Played, Least Played and Duplicates. Rows keep the list's own order
/// until a column header is clicked.
struct SmartListView: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tracks: [Track]
    let search: String
    let emptyMessage: String
    @Environment(\.palette) private var pal

    var body: some View {
        let shown = tracks.matching(search)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    if pal.isRetro {
                        Text(title.uppercased()).font(Retro.display(30)).glow(Retro.amber, radius: 4)
                    } else {
                        Text((pal.isTerminal ? "> " : "") + title).headingStyle(pal)
                    }
                    Text(subtitle).font(.caption).foregroundStyle(pal.secondaryText)
                }
                Spacer()
                PlayShuffleButtons(tracks: shown)
            }
            .padding(20)

            if shown.isEmpty {
                ContentUnavailableView(title, systemImage: systemImage, description: Text(emptyMessage))
            } else {
                TrackTable(tracks: shown, defaultSort: [])
            }
        }
        .navigationTitle(title)
    }
}

// MARK: - Albums

struct AlbumsView: View {
    let search: String
    @Environment(Library.self) private var library

    private var albums: [Album] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return library.albums }
        return library.albums.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        if library.tracks.isEmpty {
            EmptyLibraryView()
        } else {
            NavigationStack {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 44)],
                        alignment: .leading,
                        spacing: 24
                    ) {
                        ForEach(albums) { album in
                            NavigationLink(value: album) { AlbumCell(album: album) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(20)
                }
                .navigationDestination(for: Album.self) { album in
                    AlbumDetailView(albumName: album.name)
                }
            }
            .navigationTitle("Albums")
            .navigationSubtitle("\(albums.count) albums")
        }
    }
}

struct AlbumCell: View {
    let album: Album
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(key: album.artworkKey, cornerRadius: pal.isRetro ? 3 : 6)
                .shadow(color: .black.opacity(pal.theme == .normal ? 0.2 : 0.5), radius: 4, x: 2, y: 3)
                .background {
                    VinylDisc()
                        .padding(5)
                        .rotationEffect(.degrees(hovering ? 40 : 0))
                        .offset(x: hovering ? 38 : 0)
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.75), value: hovering)
                .overlay(alignment: .bottomTrailing) {
                    if hovering {
                        Button { player.play(album.tracks) } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 32))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(pal.isRetro ? Color.black : pal.buttonText, pal.isRetro ? Retro.amber : pal.buttonFill)
                                .shadow(color: .black.opacity(0.4), radius: 4)
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                    }
                }
            Text(pal.isRetro ? album.name.uppercased() : album.name)
                .font(pal.isRetro ? Font.system(size: 12, weight: .bold, design: .monospaced) : Font.headline)
                .foregroundStyle(pal.text)
                .lineLimit(1)
            Text(album.artist)
                .font(pal.isRetro ? Retro.list : Font.subheadline)
                .foregroundStyle(pal.secondaryText)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Play") { player.play(album.tracks) }
            Button("Shuffle") { player.playShuffled(album.tracks) }
            Button("Play Next") { player.playNext(album.tracks) }
            Button("Add to Up Next") { player.addToQueue(album.tracks) }
        }
    }
}

struct AlbumDetailView: View {
    let albumName: String
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        if let album = library.albums.first(where: { $0.name == albumName }) {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 20) {
                    ArtworkView(key: album.artworkKey, size: 150, cornerRadius: 8)
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 6) {
                        if pal.isRetro {
                            Text(album.name.uppercased()).font(Retro.display(30)).glow(Retro.amber, radius: 4).lineLimit(2)
                            Text(album.artist).font(Retro.handwriting(18)).foregroundStyle(Retro.cream.opacity(0.8))
                            Text("\(album.tracks.count) SONGS · \(formatTime(album.totalDuration))")
                                .font(Retro.lcd(11)).glow(Retro.lcdGreen.opacity(0.8), radius: 2)
                        } else {
                            Text((pal.isTerminal ? "> " : "") + album.name).headingStyle(pal).lineLimit(2)
                            Text(album.artist).font(.title3).foregroundStyle(pal.secondaryText)
                            Text("\(album.tracks.count) songs · \(formatTime(album.totalDuration))")
                                .font(.caption).foregroundStyle(pal.secondaryText)
                        }
                        PlayShuffleButtons(tracks: album.tracks).padding(.top, 6)
                    }
                    Spacer()
                }
                .padding(20)
                TrackTable(tracks: album.tracks, defaultSort: [])
            }
            .navigationTitle(album.name)
        } else {
            ContentUnavailableView("Album Not Found", systemImage: "square.stack")
        }
    }
}

// MARK: - Playlist

struct PlaylistView: View {
    let playlist: Playlist
    let search: String
    @Environment(Library.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal

    var body: some View {
        let all = library.tracks(in: playlist)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    let total = formatTime(all.reduce(0) { $0 + $1.duration })
                    if pal.isRetro {
                        Text(playlist.name).font(Retro.handwriting(30)).foregroundStyle(Retro.cream)
                        Text("\(all.count) SONGS · \(total)")
                            .font(Retro.lcd(11)).glow(Retro.lcdGreen.opacity(0.8), radius: 2)
                    } else {
                        Text((pal.isTerminal ? "> " : "") + playlist.name).headingStyle(pal)
                        Text("\(all.count) songs · \(total)").font(.caption).foregroundStyle(pal.secondaryText)
                    }
                }
                Spacer()
                Button(pal.isRetro ? "RENAME" : "Rename…") { ui.beginRename(playlist) }
                    .buttonStyle(AdaptiveKeyStyle())
                PlayShuffleButtons(tracks: all)
            }
            .padding(20)

            if all.isEmpty {
                ContentUnavailableView(
                    "Empty Playlist",
                    systemImage: "music.note.list",
                    description: Text("Right-click songs and choose Add to Playlist.")
                )
            } else {
                TrackTable(tracks: all.matching(search), playlistID: playlist.id, defaultSort: [])
            }
        }
        .navigationTitle(playlist.name)
    }
}

// MARK: - Folder

struct FolderView: View {
    let folder: MusicFolder
    let search: String
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal
    @State private var rescanning = false

    var body: some View {
        let all = library.tracks(in: folder)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    let total = formatTime(all.reduce(0) { $0 + $1.duration })
                    if pal.isRetro {
                        Text(folder.name).font(Retro.handwriting(30)).foregroundStyle(Retro.cream)
                        Text("\(all.count) SONGS · \(total)")
                            .font(Retro.lcd(11)).glow(Retro.lcdGreen.opacity(0.8), radius: 2)
                    } else {
                        Text((pal.isTerminal ? "> " : "") + folder.name).headingStyle(pal)
                        Text("\(all.count) songs · \(total)").font(.caption).foregroundStyle(pal.secondaryText)
                    }
                    Text(folder.path)
                        .font(.caption2)
                        .foregroundStyle(pal.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Spacer()
                Button {
                    rescanning = true
                    Task {
                        await library.rescan(folder)
                        rescanning = false
                    }
                } label: {
                    Label(pal.isRetro ? "RESCAN" : "Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(AdaptiveKeyStyle())
                .disabled(rescanning)
                .help("Add new songs from this folder and drop ones that were deleted")
                PlayShuffleButtons(tracks: all)
            }
            .padding(20)

            if all.isEmpty {
                ContentUnavailableView(
                    "No Songs Here",
                    systemImage: "folder",
                    description: Text("This folder has no audio files yet. Add some, then click Rescan.")
                )
            } else {
                TrackTable(tracks: all.matching(search), defaultSort: [])
            }
        }
        .navigationTitle(folder.name)
    }
}

struct PlayShuffleButtons: View {
    let tracks: [Track]
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        HStack {
            Button { player.setShuffle(false); player.play(tracks) } label: {
                Label(pal.isRetro ? "PLAY" : "Play", systemImage: "play.fill")
            }
            .buttonStyle(AdaptiveKeyStyle())
            Button { player.playShuffled(tracks) } label: {
                Label(pal.isRetro ? "SHUFFLE" : "Shuffle", systemImage: "shuffle")
            }
            .buttonStyle(AdaptiveKeyStyle())
        }
        .disabled(tracks.isEmpty)
    }
}

// MARK: - Track table

struct TrackTable: View {
    let tracks: [Track]
    var playlistID: UUID? = nil

    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal
    @State private var selection = Set<Track.ID>()
    @State private var sortOrder: [KeyPathComparator<Track>]

    init(tracks: [Track], playlistID: UUID? = nil, defaultSort: [KeyPathComparator<Track>]) {
        self.tracks = tracks
        self.playlistID = playlistID
        _sortOrder = State(initialValue: defaultSort)
    }

    private var rows: [Track] {
        sortOrder.isEmpty ? tracks : tracks.sorted(using: sortOrder)
    }

    var body: some View {
        let rows = self.rows
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("") { (track: Track) in
                if player.current?.id == track.id {
                    Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                        .glow(pal.accent, radius: pal.isRetro ? 2 : 0)
                }
            }
            .width(18)
            TableColumn("♥", value: \.favoriteSortKey) { track in
                Button {
                    library.setFavorite([track.id], !track.isFavorite)
                } label: {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(track.isFavorite ? pal.accent : pal.secondaryText.opacity(0.35))
                }
                .buttonStyle(.plain)
                .help(track.isFavorite ? "Remove from Favourites" : "Add to Favourites")
            }
            .width(22)
            TableColumn(pal.isRetro ? "TITLE" : "Title", value: \.title) { track in
                Text(track.title)
                    .font(pal.listFont)
                    .foregroundStyle(player.current?.id == track.id ? pal.accent : pal.text)
                    .fontWeight(player.current?.id == track.id && !pal.isRetro ? .semibold : nil)
            }
            TableColumn(pal.isRetro ? "ARTIST" : "Artist", value: \.artist) { track in
                Text(track.artist).font(pal.listFont).foregroundStyle(pal.secondaryText)
            }
            TableColumn(pal.isRetro ? "ALBUM" : "Album", value: \.album) { track in
                Text(track.album).font(pal.listFont).foregroundStyle(pal.secondaryText)
            }
            TableColumn(pal.isRetro ? "TIME" : "Time", value: \.duration) { track in
                Text(formatTime(track.duration))
                    .font(pal.isRetro ? Retro.list : pal.listFont.monospacedDigit())
                    .foregroundStyle(pal.numbers)
            }
            .width(60)
            TableColumn(pal.isRetro ? "PLAYS" : "Plays", value: \.plays) { track in
                Text(track.plays == 0 ? "" : "\(track.plays)")
                    .font(pal.isRetro ? Retro.list : pal.listFont.monospacedDigit())
                    .foregroundStyle(pal.numbers)
            }
            .width(48)
            TableColumn(pal.isRetro ? "FORMAT" : "Format", value: \.format) { track in
                Text(track.format).font(pal.listFont).foregroundStyle(pal.secondaryText)
            }
            .width(56)
            TableColumn(pal.isRetro ? "ADDED" : "Added", value: \.addedSortKey) { track in
                Text(track.dateAdded.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
                    .font(pal.listFont)
                    .foregroundStyle(pal.secondaryText)
            }
            .width(min: 70, ideal: 96)
        }
        .listBackground(pal.background)
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            if !ids.isEmpty { menu(for: ids, rows: rows) }
        } primaryAction: { ids in
            guard let id = ids.first, let track = rows.first(where: { $0.id == id }) else { return }
            player.play(rows, startingAt: track)
        }
        .onDeleteCommand {
            if let playlistID { library.remove(selection, from: playlistID) }
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<Track.ID>, rows: [Track]) -> some View {
        let chosen = rows.filter { ids.contains($0.id) }
        Button("Play") {
            if chosen.count == 1 { player.play(rows, startingAt: chosen.first) } else { player.play(chosen) }
        }
        Button("Play Next") { player.playNext(chosen) }
        Button("Add to Up Next") { player.addToQueue(chosen) }
        Divider()
        if chosen.allSatisfy(\.isFavorite) {
            Button("Remove from Favourites") { library.setFavorite(ids, false) }
        } else {
            Button("Add to Favourites") { library.setFavorite(ids, true) }
        }
        Button("Edit Details…") { ui.editingTrackIDs = ids }
        if let track = chosen.first, chosen.count == 1 {
            Menu("Share Card") {
                Button("Copy") { ShareCard.copy(track) }
                Button("Save…") { ShareCard.save(track) }
            }
        }
        Divider()
        Menu("Add to Playlist") {
            Button("New Playlist from Selection") { ui.newPlaylist(in: library, with: chosen.map(\.id)) }
            if !library.playlists.isEmpty { Divider() }
            ForEach(library.playlists.filter { $0.id != playlistID }) { p in
                Button(p.name) { library.add(chosen.map(\.id), to: p.id) }
            }
        }
        if let playlistID {
            Button("Remove from Playlist") { library.remove(ids, from: playlistID) }
        }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.url)) }
        Button("Remove from Library", role: .destructive) { library.removeFromLibrary(ids) }
    }
}

// MARK: - Artwork

struct ArtworkView: View {
    let key: String?
    var size: CGFloat? = nil
    var cornerRadius: CGFloat = 6

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = ArtworkCache.shared.image(for: key) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0.15)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        Image(systemName: "music.note")
                            .font(.system(size: (size ?? 120) * 0.35))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
