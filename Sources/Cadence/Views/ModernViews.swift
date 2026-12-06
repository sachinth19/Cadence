import SwiftUI
import AppKit

// Player controls for the Normal and Pitch Black themes.

struct ModernPlayerBar: View {
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 10) {
                ArtworkView(key: player.current?.artworkKey, size: 46, cornerRadius: pal.isPitchBlack ? 4 : 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.title ?? "Not Playing")
                        .font(pal.isTerminal ? Font.system(size: 13, weight: .bold, design: .monospaced) : Font.headline)
                        .foregroundStyle(pal.text)
                        .lineLimit(1)
                    Text(player.current.map { "\($0.artist) — \($0.album)" } ?? " ")
                        .font(.subheadline)
                        .foregroundStyle(pal.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(width: 260, alignment: .leading)

            VStack(spacing: 4) {
                ModernTransport()
                ModernScrubber()
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)

            HStack(spacing: 12) {
                ModernVolume()
                iconButton("slider.vertical.3", on: false, help: "Equalizer (⌥⌘E)") { openWindow(id: "equalizer") }
                iconButton("list.bullet", on: ui.showQueue, help: "Up Next") { ui.showQueue.toggle() }
            }
            .frame(width: 200, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            ZStack {
                Rectangle().fill(pal.barBackground)
                if pal.isSynthwave { SynthwaveGrid() }
                if pal.isTerminal { Scanlines().opacity(0.25) }
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(pal.barLine)
                .frame(height: 1)
                .shadow(color: pal.barLine.opacity(pal.glow > 0 ? 0.9 : 0), radius: pal.glow)
        }
    }

    private func iconButton(_ symbol: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).foregroundStyle(on ? pal.accent : pal.secondaryText)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct ModernTransport: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 20) {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").foregroundStyle(player.shuffle ? pal.accent : pal.secondaryText)
            }
            .help("Shuffle")

            Button { player.previous() } label: { Image(systemName: "backward.fill").foregroundStyle(pal.text) }
                .help("Previous")

            Button {
                if player.current == nil { player.play(library.defaultOrder) } else { player.togglePlayPause() }
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(pal.glow > 0 ? pal.accent : pal.text)
                    .shadow(color: pal.accent.opacity(pal.glow > 0 ? 0.7 : 0), radius: pal.glow)
            }
            .help(player.isPlaying ? "Pause" : "Play")

            Button { player.next() } label: { Image(systemName: "forward.fill").foregroundStyle(pal.text) }
                .help("Next")

            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode.symbol)
                    .foregroundStyle(player.repeatMode == .off ? pal.secondaryText : pal.accent)
            }
            .help("Repeat: \(player.repeatMode.rawValue.capitalized)")
        }
        .buttonStyle(.plain)
        .font(.system(size: 15))
    }
}

struct ModernScrubber: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal
    @State private var scrubbing = false
    @State private var value: Double = 0

    private var shown: Double { scrubbing ? value : min(player.currentTime, player.duration) }

    var body: some View {
        HStack(spacing: 8) {
            Text(formatTime(shown)).frame(width: 44, alignment: .trailing)
            Slider(
                value: Binding(get: { shown }, set: { value = $0 }),
                in: 0...max(player.duration, 0.01),
                onEditingChanged: { editing in
                    if editing {
                        value = player.currentTime
                        scrubbing = true
                    } else {
                        player.seek(to: value)
                        scrubbing = false
                    }
                }
            )
            .controlSize(.small)
            .disabled(player.current == nil)
            Text("-" + formatTime(max(player.duration - shown, 0))).frame(width: 48, alignment: .leading)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(pal.secondaryText)
    }
}

struct ModernVolume: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "speaker.fill")
            Slider(
                value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }),
                in: 0...1
            )
            .controlSize(.small)
            .frame(width: 90)
            Image(systemName: "speaker.wave.3.fill")
        }
        .font(.caption)
        .foregroundStyle(pal.secondaryText)
    }
}

struct ModernMiniPlayer: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 12) {
            ArtworkView(key: player.current?.artworkKey, size: 228, cornerRadius: 10)
            VStack(spacing: 2) {
                Text(player.current?.title ?? "Not Playing").font(.headline).foregroundStyle(pal.text).lineLimit(1)
                Text(player.current?.artist ?? "Cadence").font(.subheadline).foregroundStyle(pal.secondaryText).lineLimit(1)
            }
            MiniVisualizer().frame(height: 22)
            ModernScrubber()
            ModernTransport()
            ModernVolume()
            Divider()
            HStack {
                Button("Open Cadence") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button("Equalizer") {
                    openWindow(id: "equalizer")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 260)
        .background(pal.background ?? .clear)
    }
}
