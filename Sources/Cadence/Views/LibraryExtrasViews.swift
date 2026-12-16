import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Artists

struct ArtistsView: View {
    let search: String
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        let artists = library.artists.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
        if library.tracks.isEmpty {
            EmptyLibraryView()
        } else {
            NavigationStack {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 140, maximum: 170), spacing: 28)],
                        alignment: .leading,
                        spacing: 24
                    ) {
                        ForEach(artists) { artist in
                            NavigationLink(value: artist) { ArtistCell(artist: artist) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(20)
                }
                .navigationDestination(for: ArtistEntry.self) { artist in
                    ArtistDetailView(name: artist.name)
                }
            }
            .navigationTitle("Artists")
            .navigationSubtitle("\(artists.count) artists")
        }
    }
}

private struct ArtistCell: View {
    let artist: ArtistEntry
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        VStack(spacing: 8) {
            ArtworkView(key: artist.artworkKey, cornerRadius: 200)
                .overlay(Circle().strokeBorder(pal.secondaryText.opacity(0.2), lineWidth: 1))
                .shadow(color: .black.opacity(pal.theme == .normal ? 0.15 : 0.45), radius: 4, y: 2)
            Text(artist.name)
                .font(pal.isPaper ? Paper.hand(15) : (pal.isRetro ? Font.system(size: 12, weight: .bold, design: .monospaced) : Font.headline))
                .foregroundStyle(pal.text)
                .lineLimit(1)
            Text("\(artist.tracks.count) songs")
                .font(.caption)
                .foregroundStyle(pal.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Play") { player.play(artist.tracks) }
            Button("Shuffle") { player.playShuffled(artist.tracks) }
            Button("Play Next") { player.playNext(artist.tracks) }
            Button("Add to Up Next") { player.addToQueue(artist.tracks) }
        }
    }
}

struct ArtistDetailView: View {
    let name: String
    @Environment(Library.self) private var library
    @Environment(\.palette) private var pal

    var body: some View {
        if let artist = library.artists.first(where: { $0.name.lowercased() == name.lowercased() }) {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 20) {
                    ArtworkView(key: artist.artworkKey, size: 120, cornerRadius: 60)
                    VStack(alignment: .leading, spacing: 6) {
                        if pal.isRetro {
                            Text(artist.name.uppercased()).font(Retro.display(30)).glow(Retro.amber, radius: 4).lineLimit(2)
                        } else {
                            Text((pal.isTerminal ? "> " : "") + artist.name).headingStyle(pal).lineLimit(2)
                        }
                        Text("\(artist.tracks.count) songs · \(artist.albumCount) albums · \(formatTime(artist.tracks.reduce(0) { $0 + $1.duration }))")
                            .font(.caption).foregroundStyle(pal.secondaryText)
                        PlayShuffleButtons(tracks: artist.tracks).padding(.top, 6)
                    }
                    Spacer()
                }
                .padding(20)
                TrackTable(tracks: artist.tracks, defaultSort: [])
            }
            .navigationTitle(artist.name)
        } else {
            ContentUnavailableView("Artist Not Found", systemImage: "music.mic")
        }
    }
}

// MARK: - Smart playlists

struct SmartPlaylistView: View {
    let smart: SmartPlaylist
    let search: String
    @Environment(Library.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal

    var body: some View {
        let all = library.tracks(in: smart)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    if pal.isRetro {
                        Text(smart.name).font(Retro.handwriting(30)).foregroundStyle(Retro.cream)
                    } else {
                        Text((pal.isTerminal ? "> " : "") + smart.name).headingStyle(pal)
                    }
                    Text(summary(all))
                        .font(.caption)
                        .foregroundStyle(pal.secondaryText)
                        .lineLimit(2)
                }
                Spacer()
                Button(pal.isRetro ? "RULES" : "Edit Rules…") { ui.editingSmartPlaylistID = smart.id }
                    .buttonStyle(AdaptiveKeyStyle())
                PlayShuffleButtons(tracks: all)
            }
            .padding(20)

            if all.isEmpty {
                ContentUnavailableView(
                    "No Matching Songs",
                    systemImage: "gearshape.2",
                    description: Text("This list fills itself from your library. Change its rules to match more songs.")
                )
            } else {
                TrackTable(tracks: all.matching(search), defaultSort: [])
            }
        }
        .navigationTitle(smart.name)
    }

    private func summary(_ tracks: [Track]) -> String {
        let rules = smart.rules.map { rule -> String in
            var text = "\(rule.field.title) \(rule.op.title)"
            if rule.field.usesText { text += " \u{201C}\(rule.text)\u{201D}" }
            if rule.field.usesNumber { text += " \(rule.number.formatted())" }
            return text
        }
        let joined = rules.joined(separator: smart.matchAll ? " and " : " or ")
        return "\(tracks.count) songs · " + (joined.isEmpty ? "All songs" : joined)
    }
}

struct SmartPlaylistEditor: View {
    let id: UUID
    @Environment(Library.self) private var library
    @Environment(UIState.self) private var ui
    @State private var draft = SmartPlaylist(name: "")
    @State private var loaded = false
    @State private var limitOn = false
    @State private var limit = 25

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Smart Playlist").font(.title2.bold())
            TextField("Name", text: $draft.name)
                .textFieldStyle(.roundedBorder)

            HStack {
                Text("Include songs that match")
                Picker("Match", selection: $draft.matchAll) {
                    Text("all").tag(true)
                    Text("any").tag(false)
                }
                .labelsHidden()
                .fixedSize()
                Text("of these rules:")
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(draft.rules) { rule in
                        let ruleID = rule.id
                        SmartRuleRow(rule: binding(for: ruleID)) {
                            draft.rules.removeAll { $0.id == ruleID }
                        }
                    }
                }
            }
            .frame(minHeight: 80, maxHeight: 240)

            Button {
                draft.rules.append(SmartRule())
            } label: {
                Label("Add Rule", systemImage: "plus")
            }

            Divider()

            HStack(spacing: 16) {
                Picker("Order", selection: $draft.order) {
                    ForEach(SmartOrder.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Toggle("Limit to", isOn: $limitOn)
                TextField("Songs", value: $limit, format: .number)
                    .frame(width: 60)
                    .disabled(!limitOn)
                Text("songs")
            }

            HStack {
                Text("\(library.tracks(in: currentDraft).count) songs match")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Delete", role: .destructive) {
                    if ui.selection == .smartPlaylist(id) { ui.selection = .songs }
                    library.deleteSmartPlaylist(id)
                    ui.editingSmartPlaylistID = nil
                }
                Button("Cancel") { ui.editingSmartPlaylistID = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    library.updateSmartPlaylist(currentDraft)
                    ui.editingSmartPlaylistID = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear {
            guard !loaded, let smart = library.smartPlaylist(id) else { return }
            draft = smart
            limitOn = smart.limit != nil
            limit = smart.limit ?? 25
            loaded = true
        }
    }

    /// Looks the rule up by id each time, so removing one never leaves a stale index behind.
    private func binding(for ruleID: UUID) -> Binding<SmartRule> {
        Binding(
            get: { draft.rules.first { $0.id == ruleID } ?? SmartRule(id: ruleID) },
            set: { new in
                if let i = draft.rules.firstIndex(where: { $0.id == ruleID }) { draft.rules[i] = new }
            }
        )
    }

    private var currentDraft: SmartPlaylist {
        var d = draft
        d.limit = limitOn ? max(1, limit) : nil
        return d
    }
}

private struct SmartRuleRow: View {
    @Binding var rule: SmartRule
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("Field", selection: Binding(
                get: { rule.field },
                set: { field in
                    rule.field = field
                    if !field.ops.contains(rule.op) { rule.op = field.ops[0] }
                    if field == .dateAdded || field == .lastPlayed, rule.number == 0 { rule.number = 30 }
                }
            )) {
                ForEach(SmartField.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)

            Picker("Condition", selection: $rule.op) {
                ForEach(rule.field.ops) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 180)

            if rule.field.usesText {
                TextField(rule.field == .format ? "e.g. FLAC" : "Text", text: $rule.text)
                    .textFieldStyle(.roundedBorder)
            } else if rule.field.usesNumber {
                TextField("0", value: $rule.number, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                Spacer()
            } else {
                Spacer()
            }

            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove rule")
        }
    }
}

// MARK: - Edit details

/// Changes a song's title, artist, album, number and cover inside Cadence. The music files aren't touched.
struct EditDetailsView: View {
    let ids: Set<UUID>
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var number = ""
    @State private var artwork: Data?
    @State private var loaded = false

    private var tracks: [Track] { library.tracks.filter { ids.contains($0.id) } }
    private var single: Bool { ids.count == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(single ? "Edit Details" : "Edit \(ids.count) Songs").font(.title2.bold())

            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 8) {
                    Group {
                        if let artwork, let image = NSImage(data: artwork) {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            ArtworkView(key: tracks.first?.artworkKey, cornerRadius: 0)
                        }
                    }
                    .frame(width: 140, height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    Button("Choose Cover…") { chooseCover() }
                        .controlSize(.small)
                }

                Form {
                    if single {
                        TextField("Title", text: $title)
                    }
                    TextField("Artist", text: $artist, prompt: Text(single ? "" : "Keep as is"))
                    TextField("Album", text: $album, prompt: Text(single ? "" : "Keep as is"))
                    if single {
                        TextField("Track number", text: $number)
                    }
                }
                .formStyle(.columns)
            }

            Text("Changes are saved in Cadence. Your music files aren't modified.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { ui.editingTrackIDs = [] }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let chosen = tracks
        func shared(_ value: (Track) -> String) -> String {
            let values = Set(chosen.map(value))
            return values.count == 1 ? (values.first ?? "") : ""
        }
        title = shared(\.title)
        artist = shared(\.artist)
        album = shared(\.album)
        if let first = chosen.first, single, first.trackNumber > 0 { number = "\(first.trackNumber)" }
    }

    private func chooseCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Cover"
        guard panel.runModal() == .OK, let url = panel.url,
              let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return }
        artwork = jpeg
    }

    private func save() {
        library.updateDetails(
            ids,
            title: single ? title : nil,
            artist: artist,
            album: album,
            trackNumber: single ? Int(number.trimmingCharacters(in: .whitespaces)) : nil,
            artwork: artwork
        )
        player.refresh(from: library.tracksByID)
        ui.editingTrackIDs = []
    }
}
