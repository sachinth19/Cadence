import SwiftUI
import AppKit
import CoreAudio

// MARK: - Radio page

struct RadioView: View {
    @Environment(Radio.self) private var radio
    @Environment(\.palette) private var pal
    @State private var stations: [Station] = []
    @State private var loading = false
    @State private var failure: String?
    @State private var searchText = ""
    @State private var submitted = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if radio.isActive { RadioNowPlayingCard() }
                choices
                if !radio.favorites.isEmpty {
                    section(pal.isRetro ? "FAVOURITE STATIONS" : "Favourite Stations", radio.favorites)
                }
                if !radio.recent.isEmpty && submitted.isEmpty {
                    section(pal.isRetro ? "RECENT" : "Recently Played", Array(radio.recent.prefix(8)))
                }
                results
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .navigationTitle("Radio")
        .task(id: "\(radio.choice.rawValue)|\(submitted)") { await load() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                if pal.isRetro {
                    Text("FM · AM · NET RADIO").font(Retro.display(30)).glow(Retro.amber, radius: 4)
                } else {
                    Text((pal.isTerminal ? "> " : "") + "Radio").headingStyle(pal)
                }
                Text("Live stations from Radio Browser, a free directory kept by volunteers.")
                    .font(.caption).foregroundStyle(pal.secondaryText)
            }
            Spacer()
            TextField("Search stations", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit { submitted = searchText.trimmingCharacters(in: .whitespaces) }
            if !submitted.isEmpty {
                Button("Clear") {
                    searchText = ""
                    submitted = ""
                }
            }
        }
    }

    private var choices: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(RadioChoice.allCases) { c in
                    let on = c == radio.choice
                    Button { radio.setChoice(c) } label: {
                        Text(c.title)
                            .font(.callout.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(on ? pal.accent : pal.secondaryText.opacity(0.12)))
                            .foregroundStyle(on ? (pal.theme == .normal ? Color.white : Color.black) : pal.text)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        let title = submitted.isEmpty ? "\(radio.choice.title) Stations" : "Results for \u{201C}\(submitted)\u{201D}"
        if loading && stations.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Finding stations…").foregroundStyle(pal.secondaryText)
            }
            .padding(.top, 20)
        } else if let failure, stations.isEmpty {
            ContentUnavailableView {
                Label("Can't Reach Radio Browser", systemImage: "wifi.exclamationmark")
            } description: {
                Text(failure)
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        } else if stations.isEmpty {
            Text("No stations found.").foregroundStyle(pal.secondaryText).padding(.top, 20)
        } else {
            section(pal.isRetro ? title.uppercased() : title, stations)
        }
    }

    private func section(_ title: String, _ list: [Station]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(pal.isPaper ? Paper.hand(18) : .headline).foregroundStyle(pal.text)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 10)], spacing: 10) {
                ForEach(list) { StationRow(station: $0) }
            }
        }
    }

    private func load() async {
        loading = true
        failure = nil
        defer { loading = false }
        do {
            stations = try await radio.find(radio.choice, text: submitted)
        } catch {
            stations = []
            failure = "Check your internet connection, then try again."
        }
    }
}

private struct StationRow: View {
    let station: Station
    @Environment(Radio.self) private var radio
    @Environment(\.palette) private var pal
    @State private var hovering = false

    var body: some View {
        let current = radio.station?.id == station.id
        HStack(spacing: 10) {
            StationIcon(station: station, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(station.name).font(.callout.weight(.semibold)).foregroundStyle(current ? pal.accent : pal.text).lineLimit(1)
                Text(station.details.isEmpty ? station.country : station.details)
                    .font(.caption).foregroundStyle(pal.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { radio.toggleFavorite(station) } label: {
                Image(systemName: radio.isFavorite(station) ? "heart.fill" : "heart")
                    .foregroundStyle(radio.isFavorite(station) ? pal.accent : pal.secondaryText)
            }
            .buttonStyle(.plain)
            .help("Favourite station")
            Image(systemName: current && radio.isPlaying ? "speaker.wave.2.fill" : "play.fill")
                .foregroundStyle(current ? pal.accent : pal.secondaryText)
                .frame(width: 18)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(pal.eqPanel.opacity(hovering || current ? 1 : 0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(current ? pal.accent.opacity(0.6) : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            if current { radio.togglePlayPause() } else { radio.play(station) }
        }
    }
}

struct StationIcon: View {
    let station: Station?
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2).fill(Color(white: 0.18))
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: size * 0.4))
                .foregroundStyle(.white.opacity(0.5))
            if let url = station?.iconURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fit).padding(size * 0.06).background(Color.white)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}

/// The station that's on, at the top of the Radio page.
private struct RadioNowPlayingCard: View {
    @Environment(Radio.self) private var radio
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 16) {
            StationIcon(station: radio.station, size: 84)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(radio.isPlaying ? Color.red : pal.secondaryText).frame(width: 8, height: 8)
                    Text(radio.isBuffering ? "CONNECTING" : (radio.isPlaying ? "LIVE" : "PAUSED"))
                        .font(.caption2.weight(.bold)).foregroundStyle(pal.secondaryText)
                }
                Text(radio.station?.name ?? "").font(.title3.bold()).foregroundStyle(pal.text).lineLimit(1)
                if let title = radio.nowPlaying {
                    Text(title).foregroundStyle(pal.accent).lineLimit(1)
                }
                Text(radio.station?.details ?? "").font(.caption).foregroundStyle(pal.secondaryText)
                if let error = radio.error {
                    Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer()
            RadioControls(big: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(pal.eqPanel))
    }
}

struct RadioControls: View {
    var big = false
    @Environment(Radio.self) private var radio
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: big ? 16 : 12) {
            if let s = radio.station {
                Button { radio.toggleFavorite(s) } label: {
                    Image(systemName: radio.isFavorite(s) ? "heart.fill" : "heart")
                        .foregroundStyle(radio.isFavorite(s) ? pal.accent : pal.secondaryText)
                }
                .help("Favourite station")
            }
            Button { radio.togglePlayPause() } label: {
                Image(systemName: radio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: big ? 40 : 30))
                    .foregroundStyle(pal.accent)
            }
            .help(radio.isPlaying ? "Pause" : "Play")
            Button { radio.stop() } label: {
                Image(systemName: "stop.fill").foregroundStyle(pal.secondaryText)
            }
            .help("Stop the radio and go back to your music")
            HStack(spacing: 4) {
                Image(systemName: "speaker.fill").font(.caption).foregroundStyle(pal.secondaryText)
                Slider(value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }), in: 0...1)
                    .frame(width: big ? 110 : 90)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Takes the place of the player bar while a station is on.
struct RadioPlayerBar: View {
    @Environment(Radio.self) private var radio
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 12) {
            StationIcon(station: radio.station, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(radio.station?.name ?? "").font(.headline).foregroundStyle(pal.text).lineLimit(1)
                    Text(radio.isBuffering ? "CONNECTING" : "LIVE")
                        .font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(radio.isPlaying ? Color.red : pal.secondaryText.opacity(0.4)))
                        .foregroundStyle(.white)
                }
                Text(radio.nowPlaying ?? radio.station?.details ?? "")
                    .font(.subheadline).foregroundStyle(radio.nowPlaying == nil ? pal.secondaryText : pal.accent).lineLimit(1)
            }
            .onTapGesture { ui.selection = .radio }
            Spacer()
            RadioControls()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(height: 76)
        .background(pal.barBackground)
        .overlay(alignment: .top) { Rectangle().fill(pal.barLine).frame(height: 1) }
    }
}

// MARK: - Sound Details

/// What's in the file, what Cadence does to it, and where it plays.
struct SoundDetailsView: View {
    @Environment(Player.self) private var player
    @Environment(Equalizer.self) private var eq
    @Environment(Radio.self) private var radio

    var body: some View {
        Form {
            if let s = radio.station, radio.isActive {
                Section("Radio") {
                    LabeledContent("Station", value: s.name)
                    LabeledContent("Stream", value: s.details.isEmpty ? "Unknown" : s.details)
                    LabeledContent("Effects", value: "Radio plays without the equalizer and other effects")
                }
            } else if let info = player.fileInfo, let track = player.current {
                Section("File") {
                    LabeledContent("Song", value: track.title)
                    LabeledContent("Format", value: info.codec)
                    LabeledContent("Sample rate", value: khz(info.sampleRate))
                    if info.bits > 0 { LabeledContent("Bit depth", value: "\(info.bits)-bit") }
                    LabeledContent("Channels", value: info.channels == 1 ? "Mono" : info.channels == 2 ? "Stereo" : "\(info.channels)")
                    if info.bitrate > 0 { LabeledContent("Bitrate", value: "\(info.bitrate) kbps") }
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: info.bytes, countStyle: .file))
                    if let q = player.qualityBadge { LabeledContent("Quality", value: q == "HI-RES" ? "Hi-Res lossless" : "Lossless") }
                }
                Section("What Cadence does") {
                    if player.bitPerfect {
                        LabeledContent("Bit-Perfect", value: "On: every effect is skipped")
                    } else {
                        LabeledContent("Decoding", value: "32-bit float")
                        LabeledContent("Speed", value: player.rate == 1 ? "Normal" : String(format: "%.2f× (pitch kept)", player.rate))
                        LabeledContent("Equalizer", value: eq.isEnabled ? "\(eq.mode.title), \(eq.presetName)" : "Off")
                        if eq.isEnabled {
                            LabeledContent("Preamp", value: String(format: "%+.1f dB%@", eq.preamp, eq.autoPreamp ? " (auto)" : ""))
                            if eq.bassBoost > 0 { LabeledContent("Bass", value: String(format: "+%.1f dB", eq.bassBoost)) }
                            if eq.treble > 0 { LabeledContent("Treble", value: String(format: "+%.1f dB", eq.treble)) }
                        }
                        LabeledContent("Even Volume", value: player.evenVolume ? String(format: "%+.1f dB", player.evenVolumeGain) : "Off")
                        LabeledContent("Limiter", value: player.limiterEnabled ? "On" : "Off")
                        if player.balance != 0 { LabeledContent("Balance", value: String(format: "%.0f%% %@", abs(player.balance) * 100, player.balance < 0 ? "left" : "right")) }
                        LabeledContent("Crossfade", value: player.crossfade == 0 ? "Off" : "\(Int(player.crossfade)) s")
                    }
                    LabeledContent("Skip Silence", value: player.skipSilence ? "On" : "Off")
                    LabeledContent("Volume", value: "\(Int(player.volume * 100))%")
                }
            } else {
                Text("Play a song to see its details.").foregroundStyle(.secondary)
            }
            Section("Output") {
                let device = AudioOutput.defaultDevice()
                LabeledContent("Device", value: device.flatMap(AudioOutput.name(of:)) ?? "Unknown")
                LabeledContent("Device sample rate", value: device.flatMap(AudioOutput.sampleRate(of:)).map(khz) ?? "Unknown")
                LabeledContent(
                    "Resampling",
                    value: resamplingText(device: device)
                )
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 420, minHeight: 480)
    }

    private func khz(_ rate: Double) -> String {
        let k = rate / 1000
        return k.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f kHz", k) : String(format: "%.1f kHz", k)
    }

    private func resamplingText(device: AudioDeviceID?) -> String {
        guard let info = player.fileInfo, !radio.isActive,
              let rate = device.flatMap(AudioOutput.sampleRate(of:)) else { return "—" }
        if abs(rate - info.sampleRate) < 1 { return "None: the output matches the file" }
        return "\(khz(info.sampleRate)) → \(khz(rate))" + (player.matchSampleRate || player.bitPerfect ? "" : " (turn on Match Sample Rate in Settings to avoid this)")
    }
}
