import SwiftUI
import AppKit

/// The update sheet: what's new, then Remind Me Later / Cancel / Update.
/// Also shows "Checking…", "You're up to date" and errors when checking by hand.
struct UpdatePromptView: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }

            content

            HStack {
                buttons
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private var title: String {
        switch updater.phase {
        case .checking: return "Checking for Updates…"
        case .upToDate: return "You're Up to Date"
        case .available: return "A New Version of Cadence Is Available"
        case .downloading: return "Downloading Update…"
        case .installing: return "Installing Update…"
        case .failed: return "Update Problem"
        case .idle: return "Software Update"
        }
    }

    private var subtitle: String {
        switch updater.phase {
        case .available(let release):
            return "Cadence \(release.version) is available. You have \(updater.currentVersion)."
        case .upToDate:
            return "Cadence \(updater.currentVersion) is the latest version."
        case .installing:
            return "Cadence will restart in a moment."
        default:
            return "Cadence \(updater.currentVersion)"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch updater.phase {
        case .available(let release):
            VStack(alignment: .leading, spacing: 6) {
                Text("What's New").font(.headline)
                ScrollView {
                    ReleaseNotesView(markdown: release.notes)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 220)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            }
        case .checking:
            ProgressView().controlSize(.small)
        case .downloading(let progress):
            ProgressView(value: progress) {
                Text("\(Int(progress * 100))%").font(.caption.monospacedDigit())
            }
        case .installing:
            ProgressView().controlSize(.small)
        case .failed(let message):
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .upToDate, .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch updater.phase {
        case .available(let release):
            Button("Release Page") { NSWorkspace.shared.open(release.pageURL) }
            Spacer()
            Button("Remind Me Later") { updater.remindLater() }
                .help("Ask again after Cadence has been opened 5 more times")
            Button("Cancel", role: .cancel) { updater.cancel() }
                .keyboardShortcut(.cancelAction)
            Button("Update") { updater.installUpdate() }
                .keyboardShortcut(.defaultAction)
        case .downloading, .installing, .checking:
            Spacer()
        case .failed:
            Button("Open Releases Page") {
                NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repository)/releases/latest")!)
            }
            Spacer()
            Button("Close") { updater.cancel() }
                .keyboardShortcut(.defaultAction)
        case .upToDate, .idle:
            Spacer()
            Button("OK") { updater.cancel() }
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// Renders the changelog-style release notes: "### Heading" lines and "- bullet" lines.
/// The "Install" section (instructions for downloading by hand) is left out.
struct ReleaseNotesView: View {
    let markdown: String

    private var lines: [String] {
        var out: [String] = []
        var skipping = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                skipping = line.lowercased().contains("install")
            }
            if !skipping { out.append(line) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { item in
                let line = item.element
                if line.hasPrefix("#") {
                    Text(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                        .font(.subheadline.bold())
                        .padding(.top, item.offset == 0 ? 0 : 6)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        Text(inline(String(line.dropFirst(2))))
                    }
                    .font(.callout)
                } else if !line.isEmpty {
                    Text(inline(line)).font(.callout)
                }
            }
            if lines.allSatisfy({ $0.isEmpty }) {
                Text("No release notes.").foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

/// Settings window (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            PlaybackSettingsView()
                .tabItem { Label("Playback", systemImage: "play.circle") }
            LibrarySettingsView()
                .tabItem { Label("Library", systemImage: "music.note.house") }
            UpdatesSettingsView()
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
        }
        .frame(width: 500)
    }
}

struct PlaybackSettingsView: View {
    @Environment(Player.self) private var player
    @Environment(LyricsStore.self) private var lyrics
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Reopen where you stopped",
                    isOn: Binding(get: { player.resumeOnLaunch }, set: { player.setResumeOnLaunch($0) })
                )
                LabeledContent("Crossfade") {
                    HStack {
                        Slider(value: Binding(get: { player.crossfade }, set: { player.setCrossfade($0) }), in: 0...12, step: 1)
                            .frame(width: 180)
                        Text(player.crossfade == 0 ? "Off" : "\(Int(player.crossfade)) seconds")
                            .monospacedDigit()
                            .frame(width: 80, alignment: .leading)
                    }
                }
                .disabled(player.bitPerfect)
                Toggle(
                    "Even Volume",
                    isOn: Binding(get: { player.evenVolume }, set: { player.setEvenVolume($0) })
                )
                .disabled(player.bitPerfect)
                Toggle(
                    "Skip silence at the start and end of songs",
                    isOn: Binding(get: { player.skipSilence }, set: { player.setSkipSilence($0) })
                )
            } footer: {
                Text("Even Volume measures each song the first time it plays and brings it to a similar level.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(
                    "Look up missing lyrics on LRCLIB",
                    isOn: Binding(get: { lyrics.searchOnline }, set: { lyrics.setSearchOnline($0) })
                )
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Only the song's title and artist are sent. Lyrics that are found are saved, so each song is looked up once.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(
                    "Match output sample rate",
                    isOn: Binding(get: { player.matchSampleRate }, set: { player.setMatchSampleRate($0) })
                )
                Toggle(
                    "Bit-Perfect",
                    isOn: Binding(get: { player.bitPerfect }, set: { player.setBitPerfect($0) })
                )
                Button("Sound Details…") { openWindow(id: "sounddetails") }
            } header: {
                Text("Hi-Res Output")
            } footer: {
                Text("Matching switches your Mac's output to each song's sample rate (for example 96 kHz), so nothing is resampled. Bit-Perfect also skips speed, balance, EQ, Even Volume and crossfade, so the samples reach your DAC unchanged. Keep Cadence's volume at 100% and use your Mac's or DAC's volume. Your output's original rate is restored when Cadence quits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

struct LibrarySettingsView: View {
    @Environment(Library.self) private var library

    var body: some View {
        Form {
            Section {
                HStack {
                    Button("Back Up…") { library.presentBackupPanel() }
                    Button("Restore…") { library.presentRestorePanel() }
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("A backup holds your playlists, smart playlists, favourites, play counts and history, bookmarks, edited song details and settings. Songs are matched by where they are on disk, so restore on a Mac with the same music folders.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Songs", value: library.tracks.count.formatted())
                LabeledContent("Favourites", value: library.favorites.count.formatted())
                LabeledContent("Plays recorded", value: library.history.count.formatted())
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

struct UpdatesSettingsView: View {
    @Environment(Updater.self) private var updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed version", value: updater.currentVersion)
                if let release = updater.availableRelease {
                    LabeledContent("Available", value: release.version)
                }
                LabeledContent("Last checked", value: lastCheckedText)
            }
            Section {
                Toggle(
                    "Check for updates automatically",
                    isOn: Binding(get: { updater.automaticChecks }, set: { updater.setAutomaticChecks($0) })
                )
                Toggle(
                    "Download and install updates automatically",
                    isOn: Binding(get: { updater.autoInstall }, set: { updater.setAutoInstall($0) })
                )
                .disabled(!updater.automaticChecks)
                if let ready = updater.readyToInstall {
                    HStack {
                        Text("Cadence \(ready.version) is downloaded and will be installed when you quit.")
                            .font(.callout)
                        Spacer()
                        Button("Restart Now") { updater.restartToUpdate() }
                    }
                }
                HStack {
                    Button("Check Now") {
                        openWindow(id: "main")
                        updater.checkNow()
                    }
                        .disabled(updater.phase == .checking)
                    if updater.availableRelease != nil {
                        Button("Update Now…") {
                            openWindow(id: "main")
                            updater.isPromptShown = true
                        }
                    }
                    Spacer()
                    if updater.phase == .checking { ProgressView().controlSize(.small) }
                }
            } footer: {
                Text("Cadence checks GitHub when it opens and once a day while it's open. With automatic installs on, a new version downloads quietly and replaces this one when you quit. \"Remind Me Later\" waits for 5 launches before asking again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }

    private var lastCheckedText: String {
        guard let date = updater.lastChecked else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
