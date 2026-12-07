import SwiftUI
import AppKit

// MARK: - Up Next

struct QueueView: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        let upNext = player.upNext
        List {
            Section {
                if let track = player.current {
                    QueueRow(track: track, isCurrent: true)
                } else {
                    Text(pal.isRetro ? "NOTHING PLAYING" : "Nothing playing")
                        .font(pal.listFont)
                        .foregroundStyle(pal.secondaryText)
                }
            } header: {
                header(pal.isRetro ? "NOW PLAYING" : "Now Playing")
            }
            Section {
                ForEach(Array(upNext.enumerated()), id: \.offset) { item in
                    QueueRow(track: item.element, isCurrent: false)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { player.jump(toUpNextOffset: item.offset) }
                        .contextMenu {
                            Button("Play Now") { player.jump(toUpNextOffset: item.offset) }
                            Button("Remove from Up Next") {
                                player.removeFromUpNext(at: IndexSet(integer: item.offset))
                            }
                        }
                }
                .onMove { player.moveUpNext(from: $0, to: $1) }
                .onDelete { player.removeFromUpNext(at: $0) }
            } header: {
                HStack {
                    header(pal.isRetro ? "UP NEXT" : "Up Next")
                    Spacer()
                    if !upNext.isEmpty {
                        Button(pal.isRetro ? "CLEAR" : "Clear") { player.clearUpNext() }
                            .buttonStyle(AdaptiveKeyStyle())
                    }
                }
            }
        }
        .listBackground(pal.sidebar)
    }

    @ViewBuilder
    private func header(_ title: String) -> some View {
        if pal.isRetro {
            Text(title)
                .font(.system(size: 10, weight: .heavy).width(.expanded))
                .glow(Retro.amber.opacity(0.85), radius: 2)
        } else {
            Text(title).foregroundStyle(pal.secondaryText)
        }
    }
}

struct QueueRow: View {
    let track: Track
    let isCurrent: Bool
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(key: track.artworkKey, size: 32, cornerRadius: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(pal.listFont.weight(isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? pal.accent : pal.text)
                    .lineLimit(1)
                Text(track.artist)
                    .font(pal.isRetro ? Font.system(size: 10, design: .monospaced) : Font.caption)
                    .foregroundStyle(pal.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Text(formatTime(track.duration))
                .font(pal.isRetro ? Font.system(size: 10, design: .monospaced) : Font.caption.monospacedDigit())
                .foregroundStyle(pal.numbers)
        }
    }
}

// MARK: - Menu bar

/// Picks the mini player that matches the current theme.
struct MenuBarContent: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        Group {
            if ui.theme == .retro { MiniPlayerView() } else { ModernMiniPlayer() }
        }
        .themed(ui.theme, accent: ui.accentChoice.color)
        .tracksWindowVisibility()
    }
}

// MARK: - Menu bar mini deck

struct MiniPlayerView: View {
    @Environment(Player.self) private var player
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            CassetteWindow(
                title: player.current?.title ?? "Cadence Mix",
                artist: player.current?.artist ?? "Side A",
                progress: player.duration > 0 ? player.currentTime / player.duration : 0,
                playing: player.isPlaying
            )
            .frame(height: 118)

            LCDPanel(compact: true).frame(height: 112)
            RetroScrubber()
            TransportKeys(compact: true)

            HStack(alignment: .center, spacing: 6) {
                Knob(
                    value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }),
                    label: "VOL",
                    size: 32
                )
                Spacer()
                LEDButton(title: "SHUF", isOn: player.shuffle) { player.toggleShuffle() }
                LEDButton(title: player.repeatMode == .one ? "RPT1" : "RPT", isOn: player.repeatMode != .off) {
                    player.cycleRepeat()
                }
            }

            HStack {
                Button("OPEN") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button("EQ") {
                    openWindow(id: "equalizer")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("QUIT") { NSApp.terminate(nil) }
            }
            .buttonStyle(RetroKeyStyle())
        }
        .padding(14)
        .frame(width: 300)
        .background(BrushedMetal())
    }
}
