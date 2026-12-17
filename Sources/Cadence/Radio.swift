import AVFoundation
import AppKit
import MediaPlayer
import Observation

/// An internet radio station from Radio Browser.
struct Station: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let url: String
    let language: String
    let country: String
    let codec: String
    /// kbit/s, or 0 if unknown.
    let bitrate: Int
    let icon: String

    /// e.g. "Malayalam · AAC 64 kbps".
    var details: String {
        let sound = [codec.isEmpty ? nil : codec, bitrate > 0 ? "\(bitrate) kbps" : nil].compactMap { $0 }.joined(separator: " ")
        return [language.isEmpty ? country : language, sound].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var iconURL: URL? { icon.isEmpty ? nil : URL(string: icon) }
}

/// What the station list can be narrowed down to.
enum RadioChoice: String, CaseIterable, Identifiable {
    case india, malayalam, hindi, tamil, telugu, kannada, bengali, marathi, punjabi, gujarati, odia, assamese, urdu, world
    var id: String { rawValue }

    var title: String {
        switch self {
        case .india: return "All India"
        case .world: return "World"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// The Radio Browser search field and value.
    var filter: (field: String, value: String)? {
        switch self {
        case .india: return ("countrycode", "IN")
        case .world: return nil
        default: return ("language", rawValue)
        }
    }
}

/// Radio Browser, a free directory of stations kept by volunteers.
enum RadioBrowser {
    private static let servers = ["de1", "nl1", "at1", "all"]
    private static var preferred = 0
    static let agent = "Cadence-macOS (https://github.com/sachinth19/Cadence)"

    private struct Entry: Decodable {
        let stationuuid: String
        let name: String?
        let url: String?
        let url_resolved: String?
        let language: String?
        let country: String?
        let codec: String?
        let bitrate: Int?
        let favicon: String?
    }

    /// The most popular stations first. Blocking: call off the main thread.
    static func stations(_ choice: RadioChoice, text: String) throws -> [Station] {
        var query: [(String, String)] = []
        if let f = choice.filter { query.append((f.field, f.value)) }
        if !text.isEmpty { query.append(("name", text)) }
        var found = try search(query)
        // Many stations only carry their language in their name.
        if choice.filter?.field == "language", text.isEmpty {
            found += (try? search([("name", choice.rawValue)])) ?? []
        }
        return tidy(found)
    }

    /// Tells the directory a station was played, which it uses for ranking.
    static func played(_ station: Station) {
        _ = try? get("json/url/\(station.id)")
    }

    private static func search(_ query: [(String, String)]) throws -> [Station] {
        let fields = query + [("hidebroken", "true"), ("order", "clickcount"), ("reverse", "true"), ("limit", "150")]
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        let data = try get("json/stations/search?" + (components.percentEncodedQuery ?? ""))
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        return entries.map { e in
            let lang = (e.language ?? "").split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let codec = (e.codec ?? "").uppercased()
            return Station(
                id: e.stationuuid,
                name: e.name ?? "",
                url: (e.url_resolved?.isEmpty == false ? e.url_resolved : e.url) ?? "",
                language: lang.prefix(1).uppercased() + lang.dropFirst(),
                country: e.country ?? "",
                codec: codec == "UNKNOWN" ? "" : codec,
                bitrate: e.bitrate ?? 0,
                icon: (e.favicon ?? "").hasPrefix("http") ? (e.favicon ?? "") : ""
            )
        }
    }

    /// No empty or repeated entries, tidy names.
    static func tidy(_ stations: [Station]) -> [Station] {
        var seenURLs = Set<String>()
        var seenNames = Set<String>()
        var out: [Station] = []
        for s in stations {
            let name = s.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            guard !name.isEmpty, s.url.hasPrefix("http") else { continue }
            let urlKey = (s.url.components(separatedBy: "://").last ?? s.url).trimmingCharacters(in: CharacterSet(charactersIn: "/;"))
            let nameKey = "\(name.lowercased())|\(s.bitrate)"
            guard seenURLs.insert(urlKey).inserted, seenNames.insert(nameKey).inserted else { continue }
            out.append(Station(id: s.id, name: name, url: s.url, language: s.language, country: s.country, codec: s.codec, bitrate: s.bitrate, icon: s.icon))
        }
        return out
    }

    private static func get(_ path: String) throws -> Data {
        var failure: Error = URLError(.cannotConnectToHost)
        for i in servers.indices {
            let server = (preferred + i) % servers.count
            guard let url = URL(string: "https://\(servers[server]).api.radio-browser.info/\(path)") else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            do {
                let (data, code) = try blockingFetch(request)
                guard code == 200 else { throw URLError(.badServerResponse) }
                preferred = server
                return data
            } catch {
                failure = error
            }
        }
        throw failure
    }
}

/// Plays internet radio through AVPlayer, keeps favourite and recent stations,
/// and shows what the station says is playing.
///
/// Radio and the music player take turns: starting one pauses the other.
@MainActor
@Observable
final class Radio {
    private(set) var station: Station?
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    /// "Artist - Title" as the station sends it.
    private(set) var nowPlaying: String?
    private(set) var error: String?
    private(set) var favorites: [Station]
    private(set) var recent: [Station]
    private(set) var choice: RadioChoice
    private(set) var volume: Float = 0.8

    /// Called before a station starts, so the music player can pause.
    @ObservationIgnored var onStart: (() -> Void)?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var metadata: MetadataCollector?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeObservation: NSKeyValueObservation?
    @ObservationIgnored private var results: [String: [Station]] = [:]

    /// A station is loaded (playing or paused).
    var isActive: Bool { station != nil }

    init() {
        let d = UserDefaults.standard
        favorites = Self.read("radio.favourites")
        recent = Self.read("radio.recent")
        choice = RadioChoice(rawValue: d.string(forKey: "radio.choice") ?? "") ?? .india
        player.automaticallyWaitsToMinimizeStalling = true
        timeObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor in
                guard let self else { return }
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate
                self.isPlaying = status != .paused
            }
        }
    }

    // MARK: Stations

    func setChoice(_ c: RadioChoice) {
        choice = c
        UserDefaults.standard.set(c.rawValue, forKey: "radio.choice")
    }

    /// Stations for the page; each list is fetched once per launch.
    func find(_ choice: RadioChoice, text: String) async throws -> [Station] {
        let key = "\(choice.rawValue) \(text.lowercased())"
        if let cached = results[key] { return cached }
        let found = try await Task.detached(priority: .userInitiated) { try RadioBrowser.stations(choice, text: text) }.value
        if !found.isEmpty { results[key] = found }
        return found
    }

    func isFavorite(_ s: Station) -> Bool { favorites.contains { $0.id == s.id } }

    func toggleFavorite(_ s: Station) {
        if isFavorite(s) { favorites.removeAll { $0.id == s.id } } else { favorites.append(s) }
        Self.write(favorites, "radio.favourites")
    }

    // MARK: Playback

    func play(_ s: Station) {
        guard let url = URL(string: s.url) else { return }
        onStart?()
        error = nil
        nowPlaying = nil
        station = s
        recent = [s] + recent.filter { $0.id != s.id }
        recent = Array(recent.prefix(20))
        Self.write(recent, "radio.recent")

        let item = AVPlayerItem(url: url)
        let collector = MetadataCollector { [weak self] title in
            Task { @MainActor in self?.nowPlaying = title; self?.updateNowPlayingInfo() }
        }
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(collector, queue: .main)
        item.add(output)
        metadata = collector
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let failed = item.status == .failed
            let message = item.error?.localizedDescription
            Task { @MainActor in
                guard let self, failed else { return }
                self.error = "This station isn't answering. \(message ?? "")"
                self.isPlaying = false
            }
        }
        player.replaceCurrentItem(with: item)
        player.volume = volume
        player.play()
        updateNowPlayingInfo()
        Task.detached(priority: .background) { RadioBrowser.played(s) }
    }

    func pause() {
        player.pause()
        updateNowPlayingInfo()
    }

    func resume() {
        guard let s = station else { return }
        onStart?()
        // A live stream that sat paused is stale; start it again from now.
        if player.currentItem == nil || error != nil { play(s); return }
        player.play()
        updateNowPlayingInfo()
    }

    func togglePlayPause() { isPlaying ? pause() : resume() }

    /// Ends the radio; the music player takes over the Now Playing info.
    func stop() {
        guard station != nil else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        station = nil
        nowPlaying = nil
        isPlaying = false
        isBuffering = false
        error = nil
        metadata = nil
        statusObservation = nil
    }

    func setVolume(_ v: Float) {
        volume = v
        player.volume = v
    }

    private func updateNowPlayingInfo() {
        guard let s = station else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlaying ?? s.name,
            MPMediaItemPropertyArtist: nowPlaying == nil ? s.details : s.name,
            MPMediaItemPropertyAlbumTitle: "Live Radio",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        info[MPMediaItemPropertyPlaybackDuration] = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = player.rate > 0 ? .playing : .paused
    }

    // MARK: Saving

    private static func read(_ key: String) -> [Station] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Station].self, from: data)) ?? []
    }

    private static func write(_ stations: [Station], _ key: String) {
        if let data = try? JSONEncoder().encode(stations) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Receives the "StreamTitle" a station sends with its audio.
private final class MetadataCollector: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    let onTitle: (String?) -> Void

    init(onTitle: @escaping (String?) -> Void) {
        self.onTitle = onTitle
    }

    func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        for group in groups {
            for item in group.items {
                let key = (item.identifier?.rawValue ?? "").lowercased()
                guard key.contains("streamtitle") || key.contains("title") || item.commonKey == .commonKeyTitle else { continue }
                if let text = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    onTitle(text)
                    return
                }
            }
        }
    }
}
