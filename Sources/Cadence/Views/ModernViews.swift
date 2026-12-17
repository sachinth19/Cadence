import SwiftUI
import AppKit

// Player controls for the Normal and Pitch Black themes.

struct ModernPlayerBar: View {
    @Environment(Player.self) private var player
    @Environment(Equalizer.self) private var equalizer
    @Environment(UIState.self) private var ui
    @Environment(LyricsStore.self) private var lyrics
    @Environment(\.palette) private var pal
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 10) {
                ArtworkView(key: player.current?.artworkKey, size: 46, cornerRadius: pal.isPitchBlack ? 4 : 6)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(player.current?.title ?? "Not Playing")
                            .font(titleFont)
                            .foregroundStyle(pal.text)
                            .lineLimit(1)
                        if let track = player.current { FavoriteButton(trackID: track.id) }
                    }
                    // The line being sung, when the song has synced lyrics.
                    if let line = lyrics.line(at: player.currentTime) {
                        Text("♪ " + line)
                            .font(.subheadline)
                            .foregroundStyle(pal.accent)
                            .lineLimit(1)
                            .help(player.current.map { "\($0.artist) — \($0.album)" } ?? "")
                            .onTapGesture { openWindow(id: "lyrics") }
                    } else {
                        Text(player.current.map { "\($0.artist) — \($0.album)" } ?? " ")
                            .font(.subheadline)
                            .foregroundStyle(pal.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 260, alignment: .leading)

            VStack(spacing: 4) {
                ModernTransport()
                if pal.isPaper { PaperWaveScrubber() } else { ModernScrubber() }
                StatusBadges()
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)

            HStack(spacing: 12) {
                ModernVolume()
                EQSwitch()
                iconButton("slider.vertical.3", on: equalizer.isEnabled, help: "Open Equalizer (⌥⌘E)") { openWindow(id: "equalizer") }
                iconButton("opticaldisc", on: false, help: "Now Playing: turntable and lyrics (⌥⌘P)") { openWindow(id: "nowplaying") }
                iconButton("list.bullet", on: ui.showQueue, help: "Up Next") { ui.showQueue.toggle() }
            }
            .frame(width: 290, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background { PlayerBackground() }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(pal.barLine)
                .frame(height: 1)
                .shadow(color: pal.barLine.opacity(pal.glow > 0 ? 0.9 : 0), radius: pal.glow)
        }
    }

    private var titleFont: Font {
        if pal.isPaper { return Paper.hand(15) }
        if pal.isTerminal { return .system(size: 13, weight: .bold, design: .monospaced) }
        return .headline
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
    var compact = false
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: compact ? 14 : 20) {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").foregroundStyle(player.shuffle ? pal.accent : pal.secondaryText)
            }
            .help("Shuffle")

            Button { player.previous() } label: { Image(systemName: "backward.fill").foregroundStyle(pal.text) }
                .help("Previous")

            Button { player.skip(by: -10) } label: { Image(systemName: "gobackward.10").foregroundStyle(pal.text) }
                .help("Back 10 seconds (⌥⌘←)")

            Button {
                if player.current == nil { player.play(library.defaultOrder) } else { player.togglePlayPause() }
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: compact ? 26 : 32))
                    .foregroundStyle(pal.glow > 0 ? pal.accent : pal.text)
                    .shadow(color: pal.accent.opacity(pal.glow > 0 ? 0.7 : 0), radius: pal.glow)
            }
            .help(player.isPlaying ? "Pause" : "Play")

            Button { player.skip(by: 10) } label: { Image(systemName: "goforward.10").foregroundStyle(pal.text) }
                .help("Forward 10 seconds (⌥⌘→)")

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
            HStack {
                ModernVolume()
                Spacer()
                EQSwitch()
            }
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
        .background { PlayerBackground() }
    }
}

/// Small indicators under the scrubber: speed, sleep timer, A-B repeat. Hidden when nothing is set.
struct StatusBadges: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        let items = badges
        if !items.isEmpty {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { text in
                    Text(text)
                        .font(.system(size: 9, weight: .semibold, design: pal.isTerminal ? .monospaced : .default))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(pal.accent.opacity(0.18)))
                        .foregroundStyle(pal.accent)
                }
            }
        }
    }

    private var badges: [String] {
        var out: [String] = []
        if player.bitPerfect {
            out.append("BIT-PERFECT")
        } else if let badge = player.qualityBadge {
            out.append(badge)
        }
        if let rate = player.outputRate {
            let k = rate / 1000
            out.append(k.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "OUT %.0f KHZ", k) : String(format: "OUT %.1f KHZ", k))
        }
        if player.rate != 1 && !player.bitPerfect { out.append(PlaybackOptionsView.speedLabel(player.rate)) }
        if player.sleepAtEndOfTrack { out.append("SLEEP: END OF SONG") }
        if let deadline = player.sleepDeadline {
            out.append("SLEEP \(max(1, Int((deadline.timeIntervalSinceNow / 60).rounded(.up)))) MIN")
        }
        if player.loopStart != nil { out.append(player.loopEnd == nil ? "A–" : "A–B") }
        if player.balance != 0 && !player.bitPerfect { out.append(player.balance < 0 ? "BAL L" : "BAL R") }
        return out
    }
}

/// "EQ" with an on/off switch, for the themes without the Retro deck's EQ key.
struct EQSwitch: View {
    @Environment(Equalizer.self) private var equalizer
    @Environment(\.palette) private var pal

    var body: some View {
        Toggle(isOn: Binding(get: { equalizer.isEnabled }, set: { equalizer.setEnabled($0) })) {
            Text("EQ")
                .font(.system(size: 10, weight: .bold, design: pal.isTerminal ? .monospaced : .default))
                .foregroundStyle(equalizer.isEnabled ? pal.accent : pal.secondaryText)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .fixedSize()
        .help("Turn the equalizer on or off")
    }
}
