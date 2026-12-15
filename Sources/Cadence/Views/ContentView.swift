import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(Updater.self) private var updater
    @State private var search = ""
    @State private var showOptions = false

    var body: some View {
        @Bindable var ui = ui
        let accent = ui.accentChoice.color
        let pal: Palette = {
            var p = Palette.of(ui.theme)
            if let accent { p.accent = accent }
            return p
        }()

        VStack(spacing: 0) {
            if pal.isRetro { RetroConsole() }
            NavigationSplitView {
                Sidebar()
                    .navigationSplitViewColumnWidth(min: 210, ideal: 230)
            } detail: {
                VStack(spacing: 0) {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(pal.background ?? .clear)
                    if !pal.isRetro { ModernPlayerBar() }
                }
            }
            .inspector(isPresented: $ui.showQueue) {
                QueueView()
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
            }
        }
        .background(pal.background ?? .clear)
        .font(pal.isTerminal ? Font.system(size: 13, design: .monospaced) : nil)
        .overlay {
            if pal.isTerminal { Scanlines().opacity(0.08).ignoresSafeArea() }
        }
        .frame(minWidth: pal.isRetro ? 1000 : 820, minHeight: pal.isRetro ? 680 : 520)
        .themed(ui.theme, accent: accent)
        .toolbarBackground(pal.toolbar ?? .clear, for: .windowToolbar)
        .toolbarBackground(pal.toolbar == nil ? .automatic : .visible, for: .windowToolbar)
        .searchable(text: $search, placement: .toolbar, prompt: "Songs, artists, albums")
        .toolbar {
            ToolbarItem {
                if let status = library.importStatus {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ToolbarItem {
                Button { library.presentImportPanel() } label: {
                    Label("Import Music", systemImage: "plus.rectangle.on.folder")
                }
                .help("Import music files or folders")
            }
            ToolbarItem {
                Button { showOptions.toggle() } label: {
                    Label("Playback Options", systemImage: "slider.horizontal.3")
                }
                .help("Speed, balance, sleep timer, A-B repeat, bookmarks")
                .popover(isPresented: $showOptions, arrowEdge: .bottom) {
                    PlaybackOptionsView()
                        .themed(ui.theme, accent: accent)
                }
            }
            ToolbarItem {
                Button { ui.showQueue.toggle() } label: {
                    Label("Up Next", systemImage: "list.bullet")
                }
                .help("Show Up Next")
            }
            ToolbarItem(placement: .primaryAction) {
                if ui.showVisualizer {
                    MiniVisualizer()
                        .frame(width: 104, height: 22)
                        .environment(\.palette, pal)
                        .help("Visualizer (⌃⌘V to hide)")
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { await library.importFiles(from: urls) }
            return true
        }
        .onKeyPress(.space) {
            if player.current == nil { player.play(library.defaultOrder) } else { player.togglePlayPause() }
            return .handled
        }
        .alert("Rename Playlist", isPresented: Binding(
            get: { ui.renamingPlaylistID != nil },
            set: { if !$0 { ui.renamingPlaylistID = nil } }
        )) {
            TextField("Name", text: $ui.renameText)
            Button("Rename") {
                if let id = ui.renamingPlaylistID { library.rename(id, to: ui.renameText) }
                ui.renamingPlaylistID = nil
            }
            Button("Cancel", role: .cancel) { ui.renamingPlaylistID = nil }
        }
        .sheet(isPresented: Binding(get: { updater.isPromptShown }, set: { updater.isPromptShown = $0 })) {
            UpdatePromptView()
                .interactiveDismissDisabled()
        }
        .tracksWindowVisibility()
    }

    @ViewBuilder
    private var detail: some View {
        switch ui.selection {
        case .songs, .none:
            SongsView(search: search)
        case .albums:
            AlbumsView(search: search)
        case .recentlyPlayed:
            SmartListView(
                title: "Recently Played", subtitle: "Your last 100 songs, newest first.",
                systemImage: "clock", tracks: library.recentlyPlayed, search: search,
                emptyMessage: "Songs appear here once you've listened to at least half of them."
            )
        case .mostPlayed:
            SmartListView(
                title: "Most Played", subtitle: "Your top 100 songs by play count.",
                systemImage: "flame", tracks: library.mostPlayed, search: search,
                emptyMessage: "Play some music and your favourites will show up here."
            )
        case .leastPlayed:
            SmartListView(
                title: "Least Played", subtitle: "Never-played songs first, then the rarely played.",
                systemImage: "tortoise", tracks: library.leastPlayed, search: search,
                emptyMessage: "Your library is empty."
            )
        case .duplicates:
            SmartListView(
                title: "Duplicates",
                subtitle: "Same title and artist, within 2 seconds in length. Right-click → Remove from Library to delete extras.",
                systemImage: "doc.on.doc", tracks: library.duplicates, search: search,
                emptyMessage: "No duplicate songs found."
            )
        case .playlist(let id):
            if let playlist = library.playlist(id) {
                PlaylistView(playlist: playlist, search: search)
                    .id(id)
            } else {
                ContentUnavailableView("Playlist Not Found", systemImage: "music.note.list")
            }
        case .folder(let id):
            if let folder = library.folder(id) {
                FolderView(folder: folder, search: search)
                    .id(id)
            } else {
                ContentUnavailableView("Folder Not Found", systemImage: "folder")
            }
        }
    }
}

struct Sidebar: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal

    var body: some View {
        @Bindable var ui = ui

        List(selection: $ui.selection) {
            Section {
                Label("Songs", systemImage: "music.note").tag(SidebarItem.songs)
                Label("Albums", systemImage: "square.stack").tag(SidebarItem.albums)
                Label("Recently Played", systemImage: "clock").tag(SidebarItem.recentlyPlayed)
                Label("Most Played", systemImage: "flame").tag(SidebarItem.mostPlayed)
                Label("Least Played", systemImage: "tortoise").tag(SidebarItem.leastPlayed)
                Label("Duplicates", systemImage: "doc.on.doc").tag(SidebarItem.duplicates)
            } header: {
                sectionHeader(pal.isRetro ? "LIBRARY" : "Library")
            }
            Section {
                ForEach(library.playlists) { playlist in
                    Label(playlist.name, systemImage: "music.note.list")
                        .tag(SidebarItem.playlist(playlist.id))
                        .contextMenu {
                            Button("Rename…") { ui.beginRename(playlist) }
                            Button("Delete Playlist", role: .destructive) {
                                if ui.selection == .playlist(playlist.id) { ui.selection = .songs }
                                library.deletePlaylist(playlist.id)
                            }
                        }
                }
            } header: {
                sectionHeader(pal.isRetro ? "MIXTAPES" : "Playlists")
            }
            Section {
                ForEach(library.folders) { folder in
                    Label(folder.name, systemImage: "folder")
                        .tag(SidebarItem.folder(folder.id))
                        .help(folder.path)
                        .contextMenu {
                            Button("Play") { player.play(library.tracks(in: folder)) }
                            Button("Shuffle") { player.playShuffled(library.tracks(in: folder)) }
                            Divider()
                            Button("Rescan Folder") { Task { await library.rescan(folder) } }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                            Divider()
                            Button("Remove Folder") { removeFolder(folder, removingSongs: false) }
                            Button("Remove Folder and Its Songs", role: .destructive) {
                                removeFolder(folder, removingSongs: true)
                            }
                        }
                }
            } header: {
                sectionHeader(pal.isRetro ? "FOLDERS" : "Folders")
            }
        }
        .listBackground(pal.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                Button { ui.newPlaylist(in: library) } label: {
                    Label(pal.isRetro ? "MIXTAPE" : "Playlist", systemImage: "plus")
                }
                .help("New playlist (⌘N)")
                Button { library.presentAddFolderPanel() } label: {
                    Label(pal.isRetro ? "FOLDER" : "Folder", systemImage: "folder.badge.plus")
                }
                .help("Add a music folder (⇧⌘O)")
            }
            .buttonStyle(AdaptiveKeyStyle())
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func removeFolder(_ folder: MusicFolder, removingSongs: Bool) {
        if ui.selection == .folder(folder.id) { ui.selection = .songs }
        library.removeFolder(folder.id, removingSongs: removingSongs)
    }

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        if pal.isRetro {
            Text(title)
                .font(.system(size: 10, weight: .heavy).width(.expanded))
                .glow(Retro.amber.opacity(0.85), radius: 2)
        } else {
            Text(title).foregroundStyle(pal.secondaryText)
        }
    }
}

struct EmptyLibraryView: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        ContentUnavailableView {
            Label(
                pal.isRetro ? "No Tapes Loaded" : "No Music Yet",
                systemImage: pal.isRetro ? "recordingtape" : "music.note.house"
            )
        } description: {
            Text("Import a folder of music, or drag files and folders into this window.")
        } actions: {
            Button { library.presentImportPanel() } label: {
                Label(pal.isRetro ? "IMPORT MUSIC" : "Import Music…", systemImage: pal.isRetro ? "eject.fill" : "plus")
            }
            .buttonStyle(AdaptiveKeyStyle())
        }
    }
}
