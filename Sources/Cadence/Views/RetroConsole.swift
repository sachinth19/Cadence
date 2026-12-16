import SwiftUI

/// The hi-fi deck across the top of the main window.
struct RetroConsole: View {
    @Environment(Player.self) private var player
    @Environment(Equalizer.self) private var equalizer
    @Environment(UIState.self) private var ui
    @Environment(Library.self) private var library
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            WalnutPanel().frame(width: 22)

            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 8) {
                        CassetteWindow(
                            title: player.current?.title ?? "Cadence Mix",
                            artist: player.current?.artist ?? "Side A",
                            progress: player.duration > 0 ? player.currentTime / player.duration : 0,
                            playing: player.isPlaying
                        )
                        .frame(height: 128)
                        TransportKeys()
                    }
                    .frame(width: 236)

                    VStack(spacing: 8) {
                        LCDPanel().frame(height: 128)
                        RetroScrubber()
                    }
                    .frame(minWidth: 280, maxWidth: .infinity)

                    VUPair()
                        .frame(width: 196)

                    VStack(spacing: 6) {
                        Knob(
                            value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }),
                            label: "VOLUME",
                            size: 50
                        )
                        HStack(spacing: 4) {
                            LEDButton(title: "SHUF", isOn: player.shuffle) { player.toggleShuffle() }
                            LEDButton(title: player.repeatMode == .one ? "RPT1" : "RPT", isOn: player.repeatMode != .off) {
                                player.cycleRepeat()
                            }
                        }
                        HStack(spacing: 4) {
                            LEDButton(title: "EQ", isOn: equalizer.isEnabled) { openWindow(id: "equalizer") }
                            LEDButton(title: "LIST", isOn: ui.showQueue) { ui.showQueue.toggle() }
                        }
                    }
                    .frame(width: 108)
                }

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("CADENCE").engraved(.system(size: 13, weight: .black).width(.expanded))
                    Text("STEREO CASSETTE DECK  ·  HI-FI DIGITAL AUDIO SYSTEM").engraved()
                    Spacer()
                    if let track = player.current {
                        let loved = library.isFavorite(track.id)
                        Button {
                            library.setFavorite([track.id], !loved)
                        } label: {
                            Label("LOVE", systemImage: loved ? "heart.fill" : "heart")
                        }
                        .buttonStyle(SmallKeyStyle(lit: loved))
                        .help("Add the current song to Favourites (⌘L)")
                    }
                    Button { openWindow(id: "nowplaying") } label: {
                        Label("TURNTABLE", systemImage: "opticaldisc")
                    }
                    .buttonStyle(SmallKeyStyle(lit: false))
                    .help("Turntable and lyrics (⌥⌘P)")
                    Text("MODEL CD-3").engraved()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(BrushedMetal())

            WalnutPanel().frame(width: 22)
        }
        .frame(height: 216)
        .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.7)).frame(height: 1) }
    }
}

struct LCDPanel: View {
    @Environment(Player.self) private var player
    var compact = false

    private var nowPlayingText: String {
        guard let t = player.current else { return "INSERT CASSETTE  ·  DOUBLE-CLICK A SONG TO PLAY" }
        return "\(t.artist.uppercased())  —  \(t.title.uppercased())  ·  \(t.album.uppercased())"
    }

    private var trackCounter: String {
        guard let i = player.currentIndex else { return "TRK --/--" }
        return String(format: "TRK %02d/%02d", i + 1, player.queue.count)
    }

    var body: some View {
        LCDGlass {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: player.isPlaying ? "play.fill" : (player.current == nil ? "stop.fill" : "pause.fill"))
                        .font(.system(size: 11))
                        .glow(Retro.lcdGreen)
                    LCDTime(seconds: player.currentTime, size: compact ? 24 : 30)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(trackCounter).font(Retro.lcd(10)).glow(Retro.lcdGreen, radius: 2)
                        HStack(spacing: 6) {
                            indicator("A-B", on: player.loopEnd != nil)
                            indicator("SLP", on: player.sleepTimerActive)
                            indicator("SHUF", on: player.shuffle)
                            indicator(player.repeatMode == .one ? "RPT1" : "RPT", on: player.repeatMode != .off)
                        }
                    }
                }
                Marquee(text: nowPlayingText).frame(height: 17)
                SpectrumView(analyzer: player.analyzer).frame(height: compact ? 20 : 28)
                HStack {
                    Text(player.formatInfo.isEmpty ? "NO DISC" : player.formatInfo)
                    Spacer()
                    Text("VOL \(Int((player.volume * 100).rounded()))  ")
                    Text("-" + formatTime(max(player.duration - player.currentTime, 0)))
                }
                .font(Retro.lcd(10))
                .glow(Retro.lcdGreen.opacity(0.85), radius: 2)
                .lineLimit(1)
            }
        }
    }

    private func indicator(_ text: String, on: Bool) -> some View {
        Text(text)
            .font(Retro.lcd(9))
            .foregroundStyle(on ? Retro.lcdGreen : Retro.lcdGreen.opacity(0.12))
            .shadow(color: on ? Retro.lcdGreen.opacity(0.7) : .clear, radius: 2)
    }
}

struct VUPair: View {
    @Environment(Player.self) private var player

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                VUMeter(channel: "L") { player.analyzer.readVU(0) }
                VUMeter(channel: "R") { player.analyzer.readVU(1) }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.85)))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(LinearGradient(colors: [.black.opacity(0.3), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .padding(-1)
            )
            .frame(height: 104)
            HStack(spacing: 6) {
                Text("VOLUME").engraved()
                RetroSlider(value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }))
                Text("\(Int((player.volume * 100).rounded()))")
                    .font(Retro.lcd(10))
                    .glow(Retro.lcdGreen, radius: 2)
                    .frame(width: 24, alignment: .trailing)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.85)))
            }
        }
    }
}

struct TransportKeys: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            key("backward.fill", help: "Previous") { player.previous() }
            key("play.fill", latched: player.isPlaying, help: "Play") {
                if player.current == nil { player.play(library.defaultOrder) } else { player.resume() }
            }
            key("pause.fill", latched: !player.isPlaying && player.current != nil, help: "Pause") { player.pause() }
            key("stop.fill", help: "Stop") { player.stopAndRewind() }
            key("forward.fill", help: "Next") { player.next() }
            if !compact {
                key("eject.fill", help: "Import music") { library.presentImportPanel() }
            }
        }
    }

    private func key(_ symbol: String, latched: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: compact ? 16 : 20)
        }
        .buttonStyle(RetroKeyStyle(latched: latched))
        .help(help)
    }
}

struct RetroScrubber: View {
    @Environment(Player.self) private var player
    @State private var scrubbing = false
    @State private var value: Double = 0

    private var fraction: Double {
        player.duration > 0 ? min(player.currentTime / player.duration, 1) : 0
    }

    var body: some View {
        RetroSlider(
            value: Binding(get: { scrubbing ? value : fraction }, set: { value = $0 }),
            onEditingChanged: { editing in
                if editing {
                    value = fraction
                    scrubbing = true
                } else {
                    player.seek(to: value * player.duration)
                    scrubbing = false
                }
            }
        )
        .disabled(player.current == nil)
        .help("Seek")
    }
}

/// A small faceplate key for the deck's bottom strip.
private struct SmallKeyStyle: ButtonStyle {
    let lit: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 8, weight: .heavy).width(.expanded))
            .foregroundStyle(lit ? Retro.red : Color.black.opacity(0.72))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(
                        colors: configuration.isPressed ? [Color(white: 0.62), Color(white: 0.74)] : [Color(white: 0.95), Color(white: 0.72)],
                        startPoint: .top, endPoint: .bottom
                    ))
            )
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.black.opacity(0.4), lineWidth: 0.8))
            .contentShape(Rectangle())
    }
}
