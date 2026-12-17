import SwiftUI
import AppKit

/// Speed, balance, limiter, sleep timer, A-B repeat and bookmarks. Shown in a popover from the toolbar.
struct PlaybackOptionsView: View {
    @Environment(Player.self) private var player

    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]
    static let sleepMinutes = [15, 30, 45, 60, 90]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Speed") {
                Picker("Speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                    ForEach(Self.speeds, id: \.self) { Text(Self.speedLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            section("Balance") {
                HStack(spacing: 8) {
                    Text("L").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { Double(player.balance) }, set: { player.setBalance(Float($0)) }), in: -1...1)
                    Text("R").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Button("Center") { player.setBalance(0) }
                        .controlSize(.small)
                        .disabled(player.balance == 0)
                }
            }

            Toggle(isOn: Binding(get: { player.limiterEnabled }, set: { player.setLimiterEnabled($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Limiter")
                    Text("Stops loud peaks from distorting when the EQ boosts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Toggle(isOn: Binding(get: { player.skipSilence }, set: { player.setSkipSilence($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Skip Silence")
                    Text("Leaves out quiet gaps at the start and end of songs.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Toggle(isOn: Binding(get: { player.evenVolume }, set: { player.setEvenVolume($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Even Volume")
                    Text("Brings loud and quiet songs to a similar level.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .disabled(player.bitPerfect)

            section("Crossfade") {
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { player.crossfade }, set: { player.setCrossfade($0) }), in: 0...12, step: 1)
                    Text(player.crossfade == 0 ? "Off" : "\(Int(player.crossfade)) s")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                .disabled(player.bitPerfect)
            }

            if player.bitPerfect {
                Text("Bit-Perfect is on, so speed, balance, EQ, Even Volume and crossfade are skipped. Turn it off in Settings → Playback.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            section("Sleep Timer") {
                HStack {
                    Picker("Sleep Timer", selection: sleepBinding) {
                        Text("Off").tag(0)
                        ForEach(Self.sleepMinutes, id: \.self) { Text("\($0) minutes").tag($0) }
                        Text("End of song").tag(-1)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    SleepStatus()
                }
            }

            section("A-B Repeat") {
                HStack {
                    Button(abButtonTitle) { player.cycleABRepeat() }
                        .disabled(player.current == nil)
                    if let a = player.loopStart {
                        Text("A \(formatTime(a))" + (player.loopEnd.map { "  ·  B \(formatTime($0))" } ?? ""))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            section("Bookmarks") {
                BookmarkList()
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private var sleepBinding: Binding<Int> {
        Binding(
            get: {
                if player.sleepAtEndOfTrack { return -1 }
                guard let deadline = player.sleepDeadline else { return 0 }
                // Show the closest preset to what's left.
                let left = Int(deadline.timeIntervalSinceNow / 60)
                return Self.sleepMinutes.min(by: { abs($0 - left) < abs($1 - left) }) ?? 0
            },
            set: { value in
                switch value {
                case 0: player.setSleepTimer(minutes: nil)
                case -1: player.setSleepAtEndOfTrack()
                default: player.setSleepTimer(minutes: value)
                }
            }
        )
    }

    private var abButtonTitle: String {
        if player.loopStart == nil { return "Set A" }
        if player.loopEnd == nil { return "Set B" }
        return "Clear"
    }

    static func speedLabel(_ rate: Float) -> String {
        rate == 1 ? "1×" : String(format: "%g×", rate)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// "Pauses in 23 min" / "Pauses after this song".
struct SleepStatus: View {
    @Environment(Player.self) private var player

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            if player.sleepAtEndOfTrack {
                Label("After this song", systemImage: "moon.fill").font(.caption).foregroundStyle(.secondary)
            } else if let deadline = player.sleepDeadline {
                let minutes = max(1, Int((deadline.timeIntervalSinceNow / 60).rounded(.up)))
                Label("\(minutes) min left", systemImage: "moon.fill").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Bookmarks for the current song: click to jump, × to delete.
struct BookmarkList: View {
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let track = player.current {
                let marks = library.bookmarks(for: track.id)
                Button {
                    library.addBookmark(trackID: track.id, time: player.currentTime)
                } label: {
                    Label("Add Bookmark at \(formatTime(player.currentTime))", systemImage: "bookmark")
                }
                ForEach(marks) { mark in
                    HStack {
                        Button(formatTime(mark.time)) { player.seek(to: mark.time) }
                            .buttonStyle(.link)
                            .font(.callout.monospacedDigit())
                        Spacer()
                        Button { library.removeBookmark(mark.id) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Delete bookmark")
                    }
                }
            } else {
                Text("Play a song to add bookmarks.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The floating compact player window.
struct CompactPlayerView: View {
    @Environment(Player.self) private var player
    @Environment(\.palette) private var pal

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(key: player.current?.artworkKey, size: 64, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(player.current?.title ?? "Not Playing")
                    .font(.headline).foregroundStyle(pal.text).lineLimit(1)
                Text(player.current?.artist ?? "Cadence")
                    .font(.subheadline).foregroundStyle(pal.secondaryText).lineLimit(1)
                ModernTransport(compact: true)
                ModernScrubber()
            }
        }
        .padding(12)
        .frame(width: 400)
        .background { PlayerBackground() }
    }
}

/// Theme background, optionally tinted with the current cover's colour.
struct PlayerBackground: View {
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal

    var body: some View {
        ZStack {
            Rectangle().fill(pal.barBackground)
            if pal.isSynthwave { SynthwaveGrid() }
            if pal.isTerminal { Scanlines().opacity(0.25) }
            if ui.artworkBackground, let color = ArtworkCache.shared.averageColor(for: player.current?.artworkKey) {
                LinearGradient(
                    colors: [Color(nsColor: color).opacity(0.55), Color(nsColor: color).opacity(0.12)],
                    startPoint: .leading, endPoint: .trailing
                )
                .animation(.easeInOut(duration: 0.6), value: player.current?.id)
            }
        }
    }
}
