import SwiftUI
import AppKit

// MARK: - Panel (Now Playing window)

struct LyricsPanel: View {
    @Environment(Player.self) private var player
    @Environment(LyricsStore.self) private var store
    @Environment(\.palette) private var pal
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(pal.isTerminal ? "> lyrics" : "Lyrics").font(headingFont).foregroundStyle(pal.text)
                if let source = store.source {
                    Text(source.rawValue).font(.caption2).foregroundStyle(pal.secondaryText)
                }
                Spacer()
                Button { openWindow(id: "lyrics") } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .foregroundStyle(pal.secondaryText)
                .help("Full-screen lyrics (⌥⌘L)")
                LyricsMenu()
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            LyricsBody(style: .panel)
        }
    }

    private var headingFont: Font {
        if pal.isPaper { return Paper.hand(20) }
        if pal.isTerminal { return .system(size: 15, weight: .bold, design: .monospaced) }
        return .headline
    }
}

/// Choose a file, look online, fix the timing.
struct LyricsMenu: View {
    @Environment(Player.self) private var player
    @Environment(LyricsStore.self) private var store

    var body: some View {
        Menu {
            Button("Choose Lyrics File…") { store.chooseFile() }
            Button("Search Online Again") { store.searchAgain() }
            Button("Remove Saved Lyrics") { store.removeSaved() }
            if store.lyrics?.synced == true {
                Divider()
                Button("Show Earlier (−0.5 s)") { store.nudge(by: -0.5) }
                Button("Show Later (+0.5 s)") { store.nudge(by: 0.5) }
                Button("Reset Timing") { store.setDelay(0) }
                    .disabled(store.delay == 0)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(player.current == nil)
    }
}

// MARK: - Shared body

/// The scrolling lines, with the current one lit word by word where the lyrics have word times.
struct LyricsBody: View {
    enum Style { case panel, fullScreen }
    let style: Style
    @Environment(Player.self) private var player
    @Environment(LyricsStore.self) private var store
    @Environment(\.palette) private var pal

    var body: some View {
        if let lyrics = store.lyrics, !lyrics.lines.isEmpty {
            list(lyrics)
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Spacer()
            if store.searching {
                ProgressView().controlSize(.small)
                Text("Looking for lyrics…").foregroundStyle(secondary)
            } else {
                Image(systemName: "quote.bubble").font(.system(size: 28)).foregroundStyle(secondary)
                Text(player.current == nil ? "Play a song to see its lyrics." : "No lyrics for this song.")
                    .foregroundStyle(secondary)
                Text(store.searchOnline
                    ? "Nothing on LRCLIB either. Put a .lrc file with the same name next to the song, or choose one from the ••• menu."
                    : "Put a .lrc file with the same name next to the song, or turn on online lyrics in Settings → Playback.")
                    .font(.caption)
                    .foregroundStyle(secondary.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var secondary: Color { style == .fullScreen ? .white.opacity(0.6) : pal.secondaryText }

    private func list(_ lyrics: Lyrics) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !player.isPlaying || !lyrics.synced)) { _ in
            let time = player.currentTime
            let currentLine = lyrics.currentIndex(at: time)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: style == .fullScreen ? .center : .leading, spacing: style == .fullScreen ? 22 : 12) {
                        ForEach(lyrics.lines) { line in
                            lineView(line, current: line.id == currentLine, synced: lyrics.synced, time: time)
                                .id(line.id)
                        }
                    }
                    .padding(.horizontal, style == .fullScreen ? 60 : 20)
                    .padding(.vertical, style == .fullScreen ? 260 : 120)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: currentLine) { _, new in
                    guard let new else { return }
                    withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(new, anchor: .center) }
                }
                .onAppear {
                    if let currentLine { proxy.scrollTo(currentLine, anchor: .center) }
                }
            }
        }
    }

    @ViewBuilder
    private func lineView(_ line: LyricLine, current: Bool, synced: Bool, time: Double) -> some View {
        let lit = style == .fullScreen ? Color.white : pal.accent
        let dim = style == .fullScreen ? Color.white.opacity(0.38) : (synced ? pal.secondaryText : pal.text)
        let text: Text = {
            let words = line.text.isEmpty ? "♪" : line.text
            guard current, !line.words.isEmpty else {
                return Text(words).foregroundColor(current ? lit : dim)
            }
            // Sung words lit, the rest dimmed.
            let sungEnd = line.words.last(where: { $0.time <= time + 0.05 })?.end ?? 0
            let chars = Array(line.text)
            let sung = String(chars.prefix(min(sungEnd, chars.count)))
            let rest = String(chars.dropFirst(min(sungEnd, chars.count)))
            return Text(sung).foregroundColor(lit) + Text(rest).foregroundColor(lit.opacity(0.45))
        }()
        text
            .font(font(current: current))
            .multilineTextAlignment(style == .fullScreen ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: style == .fullScreen ? .center : .leading)
            .scaleEffect(current && style == .fullScreen ? 1.04 : 1)
            .animation(.easeOut(duration: 0.25), value: current)
            .contentShape(Rectangle())
            .onTapGesture {
                if let t = line.time { player.seek(to: t + 0.01) }
            }
    }

    private func font(current: Bool) -> Font {
        if style == .fullScreen {
            return .system(size: current ? 38 : 32, weight: .bold, design: .rounded)
        }
        if pal.isPaper { return Paper.hand(current ? 22 : 18) }
        if pal.isTerminal { return .system(size: current ? 16 : 14, weight: current ? .bold : .regular, design: .monospaced) }
        return .system(size: current ? 20 : 17, weight: current ? .bold : .semibold)
    }
}

// MARK: - Full screen

/// Big lyrics over the blurred cover. Press the green button or ⌃⌘F for full screen.
struct LyricsWindowView: View {
    @Environment(Player.self) private var player
    @Environment(LyricsStore.self) private var store
    @Environment(UIState.self) private var ui

    var body: some View {
        ZStack {
            Color.black
            if let key = player.current?.artworkKey {
                ArtworkView(key: key, cornerRadius: 0)
                    .scaledToFill()
                    .blur(radius: 70)
                    .scaleEffect(1.3)
                    .opacity(0.75)
            }
            LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ArtworkView(key: player.current?.artworkKey, size: 48, cornerRadius: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.current?.title ?? "Not Playing").font(.headline).foregroundStyle(.white)
                        Text(player.current?.artist ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    if store.lyrics?.synced == true {
                        HStack(spacing: 4) {
                            Button { store.nudge(by: -0.5) } label: { Image(systemName: "minus") }
                                .help("Show lyrics earlier")
                            Text(store.delay == 0 ? "In time" : String(format: "%+.1f s", store.delay))
                                .font(.caption.monospacedDigit())
                                .frame(width: 56)
                            Button { store.nudge(by: 0.5) } label: { Image(systemName: "plus") }
                                .help("Show lyrics later")
                        }
                        .foregroundStyle(.white.opacity(0.8))
                        .buttonStyle(.plain)
                    }
                    LyricsMenu().foregroundStyle(.white)
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)

                LyricsBody(style: .fullScreen)
                    .environment(\.palette, Palette.of(.pitchBlack))

                HStack(spacing: 28) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill") }
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 40))
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                }
                .font(.title2)
                .foregroundStyle(.white)
                .buttonStyle(.plain)
                .padding(.bottom, 26)
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 640, minHeight: 520)
        .preferredColorScheme(.dark)
        .tracksWindowVisibility()
    }
}
