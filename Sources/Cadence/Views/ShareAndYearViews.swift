import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Image export

@MainActor
enum ImageExport {
    static func render<V: View>(_ view: V, scale: CGFloat = 2) -> NSImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return renderer.nsImage
    }

    static func copy(_ image: NSImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
    }

    static func save(_ image: NSImage, suggestedName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedName.replacingOccurrences(of: "/", with: "-") + ".png"
        guard panel.runModal() == .OK, let url = panel.url,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url, options: .atomic)
    }

    /// The palette of the theme the user has chosen (Normal is drawn dark so cards look the same everywhere).
    static var palette: Palette {
        let theme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .retro
        return Palette.of(theme == .normal ? .pitchBlack : theme)
    }
}

// MARK: - Share card

/// The cover and song name as a picture for a status or a message.
@MainActor
enum ShareCard {
    static func image(for track: Track) -> NSImage? {
        ImageExport.render(ShareCardView(track: track, pal: ImageExport.palette))
    }

    static func copy(_ track: Track) {
        if let image = image(for: track) { ImageExport.copy(image) }
    }

    static func save(_ track: Track) {
        if let image = image(for: track) { ImageExport.save(image, suggestedName: "\(track.artist) - \(track.title)") }
    }
}

struct ShareCardView: View {
    let track: Track
    let pal: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ArtworkView(key: track.artworkKey, size: 380, cornerRadius: pal.isRetro || pal.isPaper ? 6 : 18)
                .shadow(color: .black.opacity(0.55), radius: 24, y: 12)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text(track.title)
                    .font(titleFont)
                    .foregroundStyle(pal.text)
                    .lineLimit(2)
                Text(track.artist)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(pal.secondaryText)
                    .lineLimit(1)
            }
            CardBars(pal: pal, seed: track.title.count &+ track.artist.count)
                .frame(height: 34)
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 30, height: 30)
                Text("Listening on Cadence")
                    .font(.system(size: 15, weight: .semibold, design: pal.isTerminal ? .monospaced : .default))
                    .foregroundStyle(pal.secondaryText)
            }
        }
        .padding(44)
        .frame(width: 540, height: 760)
        .background(CardBackground(pal: pal))
    }

    private var titleFont: Font {
        if pal.isPaper { return Paper.hand(36) }
        if pal.isTerminal { return .system(size: 30, weight: .bold, design: .monospaced) }
        if pal.isRetro { return Retro.display(38) }
        return .system(size: 34, weight: .bold)
    }
}

private struct CardBars: View {
    let pal: Palette
    let seed: Int

    var body: some View {
        Canvas { gc, size in
            var state = UInt64(truncatingIfNeeded: seed) &+ 0x2545F4914F6CDD1D
            func next() -> CGFloat {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(state >> 33) / CGFloat(UInt64(1) << 31)
            }
            let n = 48
            let gap: CGFloat = 3
            let w = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n {
                let h = max(3, size.height * (0.2 + 0.8 * next()) * (0.5 + 0.5 * sin(CGFloat(i) / CGFloat(n) * .pi)))
                let rect = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
                gc.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(pal.visualizerColor(i, of: n)))
            }
        }
    }
}

private struct CardBackground: View {
    let pal: Palette

    var body: some View {
        ZStack {
            if pal.isRetro {
                LinearGradient(colors: [Retro.walnutLight, Retro.walnutDark], startPoint: .top, endPoint: .bottom)
            } else {
                Rectangle().fill(pal.background ?? .black)
            }
            if pal.isPaper { PaperGrain() }
            if pal.isSynthwave {
                LinearGradient(colors: [Color(red: 0.16, green: 0.04, blue: 0.26), .clear], startPoint: .top, endPoint: .center)
            }
            if pal.isTerminal { Scanlines().opacity(0.15) }
        }
    }
}

// MARK: - Year in Music

struct YearStats {
    struct Entry: Identifiable {
        var id: String { name }
        let name: String
        let detail: String
        let count: Int
        let artworkKey: String?
        var trackID: UUID? = nil
    }

    let year: Int
    let plays: Int
    let minutes: Int
    let distinctSongs: Int
    let newSongs: Int
    let topSongs: [Entry]
    let topArtists: [Entry]
    let topAlbums: [Entry]
    let busiestMonth: String?

    @MainActor
    static func compute(year: Int, library: Library) -> YearStats {
        let cal = Calendar.current
        let byID = library.tracksByID
        let events = library.history.filter { cal.component(.year, from: $0.date) == year }

        var songCounts: [UUID: Int] = [:]
        var artistCounts: [String: (name: String, count: Int, art: String?)] = [:]
        var albumCounts: [String: (name: String, artist: String, count: Int, art: String?)] = [:]
        var monthCounts: [Int: Int] = [:]
        var seconds = 0.0
        for e in events {
            guard let t = byID[e.trackID] else { continue }
            songCounts[e.trackID, default: 0] += 1
            seconds += t.duration
            monthCounts[cal.component(.month, from: e.date), default: 0] += 1
            for name in t.artistNames {
                let key = name.lowercased()
                let old = artistCounts[key]
                artistCounts[key] = (old?.name ?? name, (old?.count ?? 0) + 1, old?.art ?? t.artworkKey)
            }
            let albumKey = t.album.lowercased()
            let oldAlbum = albumCounts[albumKey]
            albumCounts[albumKey] = (oldAlbum?.name ?? t.album, oldAlbum?.artist ?? t.artist, (oldAlbum?.count ?? 0) + 1, oldAlbum?.art ?? t.artworkKey)
        }

        let topSongs = songCounts.sorted { $0.value > $1.value }.prefix(5).compactMap { id, count -> Entry? in
            guard let t = byID[id] else { return nil }
            return Entry(name: t.title, detail: t.artist, count: count, artworkKey: t.artworkKey, trackID: id)
        }
        let topArtists = artistCounts.values.sorted { $0.count > $1.count }.prefix(5).map {
            Entry(name: $0.name, detail: "", count: $0.count, artworkKey: $0.art)
        }
        let topAlbums = albumCounts.values
            .filter { $0.name != "Unknown Album" }
            .sorted { $0.count > $1.count }
            .prefix(3)
            .map { Entry(name: $0.name, detail: $0.artist, count: $0.count, artworkKey: $0.art) }
        let month = monthCounts.max { $0.value < $1.value }.map { cal.monthSymbols[$0.key - 1] }
        let newSongs = library.tracks.filter { t in t.dateAdded.map { cal.component(.year, from: $0) == year } ?? false }.count

        return YearStats(
            year: year, plays: events.count, minutes: Int(seconds / 60), distinctSongs: songCounts.count,
            newSongs: newSongs, topSongs: topSongs, topArtists: topArtists, topAlbums: topAlbums, busiestMonth: month
        )
    }
}

struct YearInMusicView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal
    @State private var year = Calendar.current.component(.year, from: Date())

    private var years: [Int] {
        let cal = Calendar.current
        let set = Set(library.history.map { cal.component(.year, from: $0.date) } + [cal.component(.year, from: Date())])
        return set.sorted(by: >)
    }

    var body: some View {
        let stats = YearStats.compute(year: year, library: library)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        if pal.isRetro {
                            Text("YOUR \(String(year))").font(Retro.display(30)).glow(Retro.amber, radius: 4)
                        } else {
                            Text((pal.isTerminal ? "> " : "") + "Your \(String(year)) in Music").headingStyle(pal)
                        }
                        Text("Made on your Mac from what you played in Cadence. Nothing is uploaded.")
                            .font(.caption).foregroundStyle(pal.secondaryText)
                    }
                    Spacer()
                    if years.count > 1 {
                        Picker("Year", selection: $year) {
                            ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Menu {
                        Button("Copy as Picture") { share(stats, save: false) }
                        Button("Save as Picture…") { share(stats, save: true) }
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .fixedSize()
                    .disabled(stats.plays == 0)
                }

                if stats.plays == 0 {
                    ContentUnavailableView(
                        "Nothing Yet for \(String(year))",
                        systemImage: "sparkles",
                        description: Text("Cadence counts a play once you've heard half a song (or 4 minutes). Plays from before version 0.12 have no date, so they aren't included.")
                    )
                    .frame(minHeight: 300)
                } else {
                    YearSummary(stats: stats, pal: pal)
                    HStack(alignment: .top, spacing: 24) {
                        ranked("Top Songs", stats.topSongs, round: false)
                        ranked("Top Artists", stats.topArtists, round: true)
                    }
                    if !stats.topAlbums.isEmpty {
                        ranked("Top Albums", stats.topAlbums, round: false)
                    }
                    if !stats.topSongs.isEmpty {
                        Button {
                            let byID = library.tracksByID
                            player.play(stats.topSongs.compactMap { $0.trackID.flatMap { byID[$0] } })
                        } label: {
                            Label(pal.isRetro ? "PLAY TOP SONGS" : "Play Top Songs", systemImage: "play.fill")
                        }
                        .buttonStyle(AdaptiveKeyStyle())
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 880, alignment: .leading)
        }
        .navigationTitle("Your Year")
    }

    private func ranked(_ title: String, _ entries: [YearStats.Entry], round: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(pal.isPaper ? Paper.hand(18) : .headline).foregroundStyle(pal.text)
            ForEach(Array(entries.enumerated()), id: \.offset) { item in
                let e = item.element
                HStack(spacing: 10) {
                    Text("\(item.offset + 1)")
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(pal.accent)
                        .frame(width: 20)
                    ArtworkView(key: e.artworkKey, size: 40, cornerRadius: round ? 20 : 4)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.name).font(pal.listFont.weight(.semibold)).foregroundStyle(pal.text).lineLimit(1)
                        if !e.detail.isEmpty {
                            Text(e.detail).font(.caption).foregroundStyle(pal.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer()
                    Text("\(e.count) plays").font(.caption.monospacedDigit()).foregroundStyle(pal.numbers)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func share(_ stats: YearStats, save: Bool) {
        let card = YearCardView(stats: stats, pal: ImageExport.palette)
        guard let image = ImageExport.render(card) else { return }
        if save { ImageExport.save(image, suggestedName: "Cadence \(stats.year)") } else { ImageExport.copy(image) }
    }
}

private struct YearSummary: View {
    let stats: YearStats
    let pal: Palette

    var body: some View {
        HStack(spacing: 12) {
            tile("\(stats.minutes.formatted())", "minutes listened")
            tile("\(stats.plays.formatted())", "plays")
            tile("\(stats.distinctSongs.formatted())", "different songs")
            tile(stats.busiestMonth ?? "—", "busiest month")
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(pal.isPaper ? Paper.hand(26) : .system(size: 26, weight: .bold, design: pal.isTerminal ? .monospaced : .rounded))
                .foregroundStyle(pal.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(pal.secondaryText)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(pal.eqPanel))
    }
}

/// The Year in Music summary as a picture.
private struct YearCardView: View {
    let stats: YearStats
    let pal: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("My \(String(stats.year)) in Music")
                .font(pal.isPaper ? Paper.hand(36) : .system(size: 34, weight: .heavy, design: pal.isTerminal ? .monospaced : .default))
                .foregroundStyle(pal.text)
            HStack(spacing: 18) {
                big("\(stats.minutes.formatted())", "minutes")
                big("\(stats.distinctSongs.formatted())", "songs")
                big(stats.busiestMonth ?? "—", "top month")
            }
            list("Top songs", stats.topSongs)
            list("Top artists", stats.topArtists)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                Text("Cadence").font(.system(size: 15, weight: .semibold)).foregroundStyle(pal.secondaryText)
            }
        }
        .padding(40)
        .frame(width: 540, height: 760, alignment: .topLeading)
        .background(CardBackground(pal: pal))
    }

    private func big(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(pal.accent).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.system(size: 13)).foregroundStyle(pal.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(_ title: String, _ entries: [YearStats.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(pal.secondaryText)
            ForEach(Array(entries.prefix(5).enumerated()), id: \.offset) { item in
                HStack(spacing: 10) {
                    Text("\(item.offset + 1)").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(pal.accent).frame(width: 22)
                    ArtworkView(key: item.element.artworkKey, size: 34, cornerRadius: 4)
                    Text(item.element.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(pal.text).lineLimit(1)
                }
            }
        }
    }
}
