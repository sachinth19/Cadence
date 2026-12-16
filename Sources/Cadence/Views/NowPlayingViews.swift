import SwiftUI
import AppKit

// MARK: - Now Playing window

/// The turntable, a moving wave and synced lyrics for the current song.
struct NowPlayingView: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        NowPlayingContent()
            .themed(ui.theme, accent: ui.accentChoice.color)
            .tracksWindowVisibility()
    }
}

private struct NowPlayingContent: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                TurntableView(
                    artworkKey: player.current?.artworkKey,
                    playing: player.isPlaying,
                    loaded: player.current != nil,
                    progress: player.duration > 0 ? player.currentTime / player.duration : 0
                )
                .frame(maxWidth: 380, maxHeight: 380)

                VStack(spacing: 3) {
                    HStack(spacing: 8) {
                        Text(player.current?.title ?? "Not Playing")
                            .font(titleFont)
                            .foregroundStyle(pal.text)
                            .lineLimit(1)
                        if let track = player.current { FavoriteButton(trackID: track.id) }
                    }
                    Text(player.current.map { "\($0.artist) — \($0.album)" } ?? "Choose a song in Cadence")
                        .font(.subheadline)
                        .foregroundStyle(pal.secondaryText)
                        .lineLimit(1)
                }

                WaveView(lineWidth: 2, gain: 3)
                    .frame(height: 46)

                if pal.isPaper { PaperWaveScrubber() } else { ModernScrubber() }
                ModernTransport()
                HStack {
                    StatusBadges()
                    Spacer()
                    if let track = player.current {
                        Menu {
                            Button("Copy Share Card") { ShareCard.copy(track) }
                            Button("Save Share Card…") { ShareCard.save(track) }
                        } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
            .padding(22)
            .frame(width: 420)

            Rectangle().fill(pal.secondaryText.opacity(0.15)).frame(width: 1)

            LyricsPanel()
                .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 640)
        .background {
            ZStack {
                if pal.isRetro { BrushedMetal() } else { Rectangle().fill(pal.background ?? Color(nsColor: .windowBackgroundColor)) }
                if pal.isPaper { PaperGrain() }
                if pal.isTerminal { Scanlines().opacity(0.12) }
            }
            .ignoresSafeArea()
        }
    }

    private var titleFont: Font {
        if pal.isPaper { return Paper.hand(22) }
        if pal.isTerminal { return .system(size: 17, weight: .bold, design: .monospaced) }
        if pal.isRetro { return Retro.handwriting(22) }
        return .title3.bold()
    }
}

// MARK: - Turntable

/// Keeps the record's angle between frames so it eases out of a pause instead of jumping.
private final class SpinClock {
    var angle: Double = 0
    var last: Date?

    func advance(to date: Date, playing: Bool) -> Double {
        if playing, let last {
            // 33⅓ rpm is 200° a second; a long gap means we were paused, so take one frame.
            let dt = date.timeIntervalSince(last)
            angle += (dt > 0.25 ? 1.0 / 60 : dt) * 200
        }
        last = date
        return angle.truncatingRemainder(dividingBy: 360)
    }
}

struct TurntableView: View {
    let artworkKey: String?
    let playing: Bool
    let loaded: Bool
    let progress: Double
    @Environment(\.palette) private var pal
    @Environment(\.visualsActive) private var visualsActive
    @State private var clock = SpinClock()

    /// Rest position off the record; 12°…29° tracks the groove from the edge to the label.
    private var armAngle: Double {
        guard loaded else { return -10 }
        let p = min(max(progress, 0), 1)
        return 12 + 17 * p - (playing ? 0 : 2.5)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let disc = side * 0.78
            ZStack(alignment: .topLeading) {
                plinth(side)

                // Platter
                Circle()
                    .fill(Color(white: 0.16))
                    .frame(width: disc * 1.04, height: disc * 1.04)
                    .shadow(color: .black.opacity(0.5), radius: side * 0.02, y: side * 0.01)
                    .position(x: side * 0.45, y: side * 0.5)

                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing || !visualsActive)) { tl in
                    let angle = clock.advance(to: tl.date, playing: playing)
                    RecordView(artworkKey: artworkKey, labelColor: pal.accent)
                        .frame(width: disc, height: disc)
                        .rotationEffect(.degrees(angle))
                }
                .frame(width: disc, height: disc)
                .position(x: side * 0.45, y: side * 0.5)

                // Light across the record; doesn't turn with it.
                Circle()
                    .fill(AngularGradient(
                        colors: [.clear, .white.opacity(0.10), .clear, .clear, .white.opacity(0.06), .clear],
                        center: .center
                    ))
                    .frame(width: disc, height: disc)
                    .position(x: side * 0.45, y: side * 0.5)
                    .allowsHitTesting(false)

                Tonearm(length: side * 0.62, lifted: !playing, color: armColor)
                    .frame(width: side * 0.08, height: side * 0.62)
                    .rotationEffect(.degrees(armAngle), anchor: .top)
                    .position(x: side * 0.86, y: side * 0.14 + side * 0.31)
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: armAngle)

                Circle()
                    .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.45)], startPoint: .top, endPoint: .bottom))
                    .frame(width: side * 0.09, height: side * 0.09)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .position(x: side * 0.86, y: side * 0.14)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var armColor: Color {
        pal.isPaper ? Paper.chalk : Color(white: 0.82)
    }

    @ViewBuilder
    private func plinth(_ side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.05, style: .continuous)
        Group {
            if pal.isRetro {
                shape.fill(LinearGradient(colors: [Retro.walnutLight, Retro.walnutDark], startPoint: .topLeading, endPoint: .bottomTrailing))
            } else if pal.isPaper {
                shape.fill(Paper.raised).overlay(shape.strokeBorder(Paper.chalk.opacity(0.45), lineWidth: 1.5))
            } else {
                shape.fill(pal.eqPanel).overlay(shape.strokeBorder(pal.secondaryText.opacity(0.2), lineWidth: 1))
            }
        }
        .frame(width: side, height: side)
        .shadow(color: .black.opacity(0.35), radius: side * 0.03, y: side * 0.015)
    }
}

private struct RecordView: View {
    let artworkKey: String?
    let labelColor: Color

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Canvas { gc, size in
                    let rect = CGRect(origin: .zero, size: size)
                    gc.fill(Path(ellipseIn: rect), with: .color(Color(white: 0.04)))
                    var inset = d * 0.03
                    while inset < d * 0.30 {
                        gc.stroke(Path(ellipseIn: rect.insetBy(dx: inset, dy: inset)), with: .color(.white.opacity(0.055)), lineWidth: 0.6)
                        inset += max(1.6, d * 0.008)
                    }
                }
                Group {
                    if ArtworkCache.shared.image(for: artworkKey) != nil {
                        ArtworkView(key: artworkKey, cornerRadius: 0)
                    } else {
                        ZStack {
                            labelColor
                            Text("CADENCE").font(.system(size: d * 0.04, weight: .black).width(.expanded)).foregroundStyle(.black.opacity(0.6))
                        }
                    }
                }
                .frame(width: d * 0.38, height: d * 0.38)
                .clipShape(Circle())
                Circle().fill(Color(white: 0.75)).frame(width: d * 0.025, height: d * 0.025)
            }
            .frame(width: d, height: d)
        }
    }
}

private struct Tonearm: View {
    let length: CGFloat
    let lifted: Bool
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .top) {
                Capsule()
                    .fill(LinearGradient(colors: [color, color.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(3, w * 0.12), height: length * 0.92)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(white: 0.2))
                    .frame(width: w * 0.42, height: length * 0.13)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(color.opacity(0.6), lineWidth: 1))
                    .offset(y: length * 0.87)
            }
            .frame(width: w, height: length, alignment: .top)
            .shadow(color: .black.opacity(lifted ? 0.25 : 0.55), radius: lifted ? 6 : 2, x: lifted ? 5 : 1, y: lifted ? 6 : 2)
            .scaleEffect(lifted ? 1.02 : 1, anchor: .top)
        }
    }
}

// MARK: - Wave

/// A live oscilloscope line drawn from what's playing.
struct WaveView: View {
    var lineWidth: CGFloat = 2
    var gain: Float = 3
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal
    @Environment(\.visualsActive) private var visualsActive

    var body: some View {
        let pal = self.pal
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !visualsActive || !player.isPlaying)) { tl in
            let wave = player.analyzer.readWaveform()
            Canvas { gc, size in
                _ = tl.date
                guard wave.count > 1 else { return }
                let mid = size.height / 2
                var path = Path()
                for (i, v) in wave.enumerated() {
                    let x = CGFloat(i) / CGFloat(wave.count - 1) * size.width
                    // Taper the ends so the line meets the centre.
                    let edge = sin(Double(i) / Double(wave.count - 1) * .pi)
                    let y = mid - CGFloat(max(-1, min(1, v * gain))) * mid * 0.92 * CGFloat(edge)
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                let colors = pal.visualizer.count > 1 ? pal.visualizer : [pal.accent, pal.accent]
                gc.stroke(
                    path,
                    with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .shadow(color: pal.accent.opacity(pal.glow > 0 ? 0.6 : 0), radius: pal.glow)
    }
}

/// Paper's seek bar: a hand-drawn wave that turns red as the song plays. Drag or click to seek.
struct PaperWaveScrubber: View {
    @Environment(Player.self) private var player
    @State private var dragging: Double?

    var body: some View {
        let progress = dragging ?? (player.duration > 0 ? min(player.currentTime / player.duration, 1) : 0)
        let seed = player.current?.id.hashValue ?? 7
        VStack(spacing: 2) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    PaperWaveShape(seed: seed).fill(Paper.chalk.opacity(0.35))
                    PaperWaveShape(seed: seed)
                        .fill(Paper.red)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: width * CGFloat(progress))
                        }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in dragging = min(max(Double(g.location.x / max(width, 1)), 0), 1) }
                        .onEnded { g in
                            let f = min(max(Double(g.location.x / max(width, 1)), 0), 1)
                            player.seek(to: f * player.duration)
                            dragging = nil
                        }
                )
            }
            .frame(height: 30)
            .disabled(player.current == nil)
            HStack {
                Text(formatTime(progress * player.duration))
                Spacer()
                Text("-" + formatTime(max(player.duration * (1 - progress), 0)))
            }
            .font(Paper.hand(11))
            .foregroundStyle(Paper.chalk.opacity(0.6))
        }
    }
}

/// Wobbly bars, the same for a given song each time.
private struct PaperWaveShape: Shape {
    let seed: Int

    func path(in rect: CGRect) -> Path {
        var state = UInt64(bitPattern: Int64(seed)) | 1
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(state >> 33) / CGFloat(UInt64(1) << 31)
        }
        var p = Path()
        let count = max(Int(rect.width / 4), 8)
        let step = rect.width / CGFloat(count)
        let mid = rect.midY
        for i in 0..<count {
            let shape = 0.35 + 0.65 * sin(CGFloat(i) / CGFloat(count) * .pi)
            let h = max(2, rect.height * shape * (0.25 + 0.75 * next()))
            let x = rect.minX + CGFloat(i) * step + next() * 0.6
            p.addRoundedRect(
                in: CGRect(x: x, y: mid - h / 2, width: step * 0.55, height: h),
                cornerSize: CGSize(width: 1, height: 1)
            )
        }
        return p
    }
}

// MARK: - Lyrics

struct LyricsPanel: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal
    @State private var lyrics: Lyrics?
    @State private var loadedFor: UUID?
    @State private var reloadToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(pal.isTerminal ? "> lyrics" : "Lyrics").font(headingFont).foregroundStyle(pal.text)
                Spacer()
                if let track = player.current {
                    Menu {
                        Button("Choose Lyrics File…") {
                            if LyricsLoader.presentChooser(for: track) { reloadToken += 1 }
                        }
                        Button("Remove Chosen Lyrics") {
                            LyricsLoader.removeSaved(for: track.id)
                            reloadToken += 1
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            if let lyrics, !lyrics.lines.isEmpty {
                lyricsList(lyrics)
            } else {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "quote.bubble").font(.system(size: 28)).foregroundStyle(pal.secondaryText)
                    Text(player.current == nil ? "Play a song to see its lyrics." : "No lyrics for this song.")
                        .foregroundStyle(pal.secondaryText)
                    Text("Put a .lrc file with the same name next to the song, or choose one from the ••• menu.")
                        .font(.caption)
                        .foregroundStyle(pal.secondaryText.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 260)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .task(id: "\(player.current?.id.uuidString ?? "-")#\(reloadToken)") {
            guard let track = player.current else {
                lyrics = nil
                return
            }
            let found = await LyricsLoader.load(for: track)
            lyrics = found
            loadedFor = track.id
        }
    }

    private var headingFont: Font {
        if pal.isPaper { return Paper.hand(20) }
        if pal.isTerminal { return .system(size: 15, weight: .bold, design: .monospaced) }
        return .headline
    }

    private func lyricsList(_ lyrics: Lyrics) -> some View {
        let currentLine = lyrics.currentIndex(at: player.currentTime)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(lyrics.lines) { line in
                        let isCurrent = line.id == currentLine
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(lineFont(current: isCurrent))
                            .foregroundStyle(isCurrent ? pal.accent : (lyrics.synced ? pal.secondaryText : pal.text))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let t = line.time { player.seek(to: t) }
                            }
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 120)
                .textSelection(.enabled)
            }
            .onChange(of: currentLine) { _, new in
                guard let new else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    private func lineFont(current: Bool) -> Font {
        if pal.isPaper { return Paper.hand(current ? 22 : 18) }
        if pal.isTerminal { return .system(size: current ? 16 : 14, weight: current ? .bold : .regular, design: .monospaced) }
        return .system(size: current ? 20 : 17, weight: current ? .bold : .semibold)
    }
}

// MARK: - Favourite

struct FavoriteButton: View {
    let trackID: UUID
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        let on = library.isFavorite(trackID)
        Button {
            library.setFavorite([trackID], !on)
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .foregroundStyle(on ? pal.accent : pal.secondaryText)
        }
        .buttonStyle(.plain)
        .help(on ? "Remove from Favourites (⌘L)" : "Add to Favourites (⌘L)")
    }
}
