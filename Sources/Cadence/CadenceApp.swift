import SwiftUI
import AppKit

/// Receives files opened from Finder ("Open With", double-click, or dropped on the Dock icon).
/// Files that arrive before the window is ready are held until a handler is set.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var handler: (([URL]) -> Void)?
    private var pending: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        if let handler { handler(urls) } else { pending.append(contentsOf: urls) }
    }

    func setOpenHandler(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        if !pending.isEmpty {
            handler(pending)
            pending.removeAll()
        }
    }
}

@main
struct CadenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var library = Library()
    @State private var equalizer: Equalizer
    @State private var player: Player
    @State private var ui: UIState
    @State private var updater = Updater()
    @State private var lyrics: LyricsStore
    @State private var radio: Radio

    init() {
        _ui = State(initialValue: UIState())
        let eq = Equalizer()
        _equalizer = State(initialValue: eq)
        let player = Player(equalizer: eq)
        let lyrics = LyricsStore()
        let radio = Radio()
        // Radio and music take turns; lyrics follow the current song.
        player.radio = radio
        radio.setVolume(player.volume)
        radio.onStart = { [weak player] in player?.pauseForRadio() }
        player.onCurrentChanged = { [weak lyrics] track in lyrics?.show(track) }
        _player = State(initialValue: player)
        _lyrics = State(initialValue: lyrics)
        _radio = State(initialValue: radio)
        // Lets `swift run` behave like a normal app (Dock icon, key window).
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("Cadence", id: "main") {
            ContentView()
                .environment(library)
                .environment(player)
                .environment(equalizer)
                .environment(ui)
                .environment(updater)
                .environment(lyrics)
                .environment(radio)
                .onAppear {
                    updater.appLaunched()
                    player.onTrackPlayed = { [library] id in library.markPlayed(id) }
                    player.onLoudnessMeasured = { [library] id, value in library.setLoudness(id, value) }
                    player.restoreSession(tracksByID: library.tracksByID)
                    appDelegate.setOpenHandler { [library, player] urls in
                        Task { @MainActor in
                            let tracks = await library.importFiles(from: urls)
                            guard let first = tracks.first else { return }
                            if tracks.count == 1 {
                                // One song opened: carry on through the rest of its folder afterwards.
                                let folder = first.url.deletingLastPathComponent().standardizedFileURL.path
                                let siblings = library.tracks
                                    .filter { $0.url.deletingLastPathComponent().standardizedFileURL.path == folder }
                                    .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
                                player.play(siblings, startingAt: first)
                            } else {
                                player.play(tracks)
                            }
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }
        }
        .defaultSize(width: 1220, height: 820)
        .commands { CadenceCommands(library: library, player: player, equalizer: equalizer, ui: ui, updater: updater) }

        Settings {
            SettingsView()
                .environment(updater)
                .environment(player)
                .environment(library)
                .environment(lyrics)
                .environment(radio)
        }

        Window("Now Playing", id: "nowplaying") {
            NowPlayingView()
                .environment(library)
                .environment(player)
                .environment(ui)
                .environment(lyrics)
                .environment(radio)
        }
        .defaultSize(width: 860, height: 660)

        Window("Lyrics", id: "lyrics") {
            LyricsWindowView()
                .environment(player)
                .environment(ui)
                .environment(lyrics)
        }
        .defaultSize(width: 900, height: 700)

        Window("Sound Details", id: "sounddetails") {
            SoundDetailsView()
                .environment(player)
                .environment(equalizer)
                .environment(radio)
        }
        .defaultSize(width: 460, height: 620)

        Window("Equalizer", id: "equalizer") {
            EqualizerView()
                .environment(equalizer)
                .environment(ui)
        }
        .windowResizability(.contentSize)

        Window("Mini Player", id: "mini") {
            CompactPlayerView()
                .environment(library)
                .environment(player)
                .environment(ui)
                .environment(lyrics)
                .environment(radio)
                .themed(ui.theme, accent: ui.accentChoice.color)
                .floatingWindow()
                .tracksWindowVisibility()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarContent()
                .environment(library)
                .environment(player)
                .environment(equalizer)
                .environment(ui)
                .environment(lyrics)
                .environment(radio)
        } label: {
            Label("Cadence", systemImage: "recordingtape")
        }
        .menuBarExtraStyle(.window)
    }
}

struct CadenceCommands: Commands {
    let library: Library
    let player: Player
    let equalizer: Equalizer
    let ui: UIState
    let updater: Updater
    @Environment(\.openWindow) private var openWindow

    private func themeBinding(_ theme: AppTheme) -> Binding<Bool> {
        Binding(get: { ui.theme == theme }, set: { if $0 { ui.setTheme(theme) } })
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                openWindow(id: "main")
                updater.checkNow()
            }
        }

        CommandGroup(before: .toolbar) {
            ForEach(AppTheme.allCases) { theme in
                Toggle(theme.title, isOn: themeBinding(theme))
                    .keyboardShortcut(theme.shortcut, modifiers: [.command, .control])
            }
            Divider()
            Picker("Accent Colour", selection: Binding(get: { ui.accentChoice }, set: { ui.setAccent($0) })) {
                ForEach(AccentChoice.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Tint with Album Colours", isOn: Binding(get: { ui.artworkBackground }, set: { ui.setArtworkBackground($0) }))
            Toggle("Show Visualizer", isOn: Binding(get: { ui.showVisualizer }, set: { ui.setShowVisualizer($0) }))
                .keyboardShortcut("v", modifiers: [.command, .control])
            Toggle("Wave Visualizer", isOn: Binding(get: { ui.waveVisualizer }, set: { ui.setWaveVisualizer($0) }))
            Divider()
        }

        CommandGroup(before: .windowList) {
            Button("Mini Player") { openWindow(id: "mini") }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Now Playing") { openWindow(id: "nowplaying") }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Lyrics") { openWindow(id: "lyrics") }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Sound Details") { openWindow(id: "sounddetails") }
                .keyboardShortcut("d", modifiers: [.command, .option])
            Button("Radio") {
                openWindow(id: "main")
                ui.selection = .radio
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
        }

        CommandGroup(replacing: .newItem) {
            Button("New Playlist") { ui.newPlaylist(in: library) }
                .keyboardShortcut("n")
            Button("New Smart Playlist") {
                openWindow(id: "main")
                ui.newSmartPlaylist(in: library)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Import Music…") { library.presentImportPanel() }
                .keyboardShortcut("o")
            Button("Add Folder…") { library.presentAddFolderPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Back Up Library…") { library.presentBackupPanel() }
            Button("Restore from Backup…") { library.presentRestorePanel() }
        }

        CommandMenu("Controls") {
            Button("Play / Pause") {
                if player.current == nil { player.play(library.defaultOrder) } else { player.togglePlayPause() }
            }
            .keyboardShortcut(.return, modifiers: .command)
            Button("Next") { player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Previous") { player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("Forward 10 Seconds") { player.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Back 10 Seconds") { player.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Picker("Speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach(PlaybackOptionsView.speeds, id: \.self) { Text(PlaybackOptionsView.speedLabel($0)).tag($0) }
            }
            Menu("Sleep Timer") {
                Button("Off") { player.setSleepTimer(minutes: nil) }
                Divider()
                ForEach(PlaybackOptionsView.sleepMinutes, id: \.self) { m in
                    Button("\(m) Minutes") { player.setSleepTimer(minutes: m) }
                }
                Button("End of Current Song") { player.setSleepAtEndOfTrack() }
            }
            Button("A-B Repeat: Set Point / Clear") { player.cycleABRepeat() }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Button("Add Bookmark") {
                if let track = player.current { library.addBookmark(trackID: track.id, time: player.currentTime) }
            }
            .keyboardShortcut("d")
            Button(player.current.map { library.isFavorite($0.id) } == true ? "Remove from Favourites" : "Add to Favourites") {
                if let track = player.current { library.setFavorite([track.id], !library.isFavorite(track.id)) }
            }
            .keyboardShortcut("l")
            .disabled(player.current == nil)
            Button("Edit Details of Current Song…") {
                if let track = player.current {
                    openWindow(id: "main")
                    ui.editingTrackIDs = [track.id]
                }
            }
            .keyboardShortcut("i")
            .disabled(player.current == nil)
            Menu("Share Card") {
                Button("Copy") { if let track = player.current { ShareCard.copy(track) } }
                Button("Save…") { if let track = player.current { ShareCard.save(track) } }
            }
            .disabled(player.current == nil)
            Divider()
            Toggle("Limiter", isOn: Binding(get: { player.limiterEnabled }, set: { player.setLimiterEnabled($0) }))
            Button("Reset Balance") { player.setBalance(0) }
            Divider()
            Button("Increase Volume") { player.setVolume(player.volume + 0.1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button("Decrease Volume") { player.setVolume(player.volume - 0.1) }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Divider()
            Button("Toggle Shuffle") { player.toggleShuffle() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Cycle Repeat") { player.cycleRepeat() }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Divider()
            Button("Show / Hide Up Next") { ui.showQueue.toggle() }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Button("Equalizer") { openWindow(id: "equalizer") }
                .keyboardShortcut("e", modifiers: [.command, .option])
            Button("Import AutoEq Headphone File…") { equalizer.presentAutoEqImport() }
        }
    }
}
