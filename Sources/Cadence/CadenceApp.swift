import SwiftUI
import AppKit

@main
struct CadenceApp: App {
    @State private var library = Library()
    @State private var equalizer: Equalizer
    @State private var player: Player
    @State private var ui: UIState

    init() {
        Self.migrateLegacyDefaults()
        _ui = State(initialValue: UIState())
        let eq = Equalizer()
        _equalizer = State(initialValue: eq)
        _player = State(initialValue: Player(equalizer: eq))
        // Lets `swift run` behave like a normal app (Dock icon, key window).
        NSApplication.shared.setActivationPolicy(.regular)
    }

    /// Settings were stored under the pre-0.8 bundle identifier; copy them across once.
    private static func migrateLegacyDefaults() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedLegacyDefaults"),
              let legacy = UserDefaults(suiteName: "com.example.cadence") else { return }
        let keys = [
            "volume", "shuffle", "repeat", "theme", "showVisualizer", "didApplyTerminalDefault",
            "eq.gains", "eq.preamp", "eq.enabled", "eq.preset",
        ]
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = legacy.object(forKey: key) { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: "migratedLegacyDefaults")
    }

    var body: some Scene {
        Window("Cadence", id: "main") {
            ContentView()
                .environment(library)
                .environment(player)
                .environment(equalizer)
                .environment(ui)
        }
        .defaultSize(width: 1220, height: 820)
        .commands { CadenceCommands(library: library, player: player, ui: ui) }

        Window("Equalizer", id: "equalizer") {
            EqualizerView()
                .environment(equalizer)
                .environment(ui)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarContent()
                .environment(library)
                .environment(player)
                .environment(equalizer)
                .environment(ui)
        } label: {
            Label("Cadence", systemImage: "recordingtape")
        }
        .menuBarExtraStyle(.window)
    }
}

struct CadenceCommands: Commands {
    let library: Library
    let player: Player
    let ui: UIState
    @Environment(\.openWindow) private var openWindow

    private func themeBinding(_ theme: AppTheme) -> Binding<Bool> {
        Binding(get: { ui.theme == theme }, set: { if $0 { ui.setTheme(theme) } })
    }

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            ForEach(AppTheme.allCases) { theme in
                Toggle(theme.title, isOn: themeBinding(theme))
                    .keyboardShortcut(theme.shortcut, modifiers: [.command, .control])
            }
            Divider()
            Toggle("Show Visualizer", isOn: Binding(get: { ui.showVisualizer }, set: { ui.setShowVisualizer($0) }))
                .keyboardShortcut("v", modifiers: [.command, .control])
            Divider()
        }

        CommandGroup(replacing: .newItem) {
            Button("New Playlist") { ui.newPlaylist(in: library) }
                .keyboardShortcut("n")
            Button("Import Music…") { library.presentImportPanel() }
                .keyboardShortcut("o")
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
        }
    }
}
