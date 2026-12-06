import SwiftUI
import AVFoundation
import MediaPlayer
import Observation

/// Playback engine: AVAudioEngine (player → equalizer → output), queue, shuffle/repeat,
/// media keys and Now Playing.
@MainActor
@Observable
final class Player {
    private(set) var queue: [Track] = []
    private(set) var currentIndex: Int?
    private(set) var isPlaying = false
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var volume: Float = 0.8
    var currentTime: Double = 0
    /// e.g. "FLAC 44.1KHZ 16BIT STEREO", shown on the LCD.
    private(set) var formatInfo = ""

    /// Spectrum + VU levels for the retro displays (fed by a tap after the EQ).
    let analyzer = Analyzer()
    @ObservationIgnored private var tapInstalled = false

    /// The list playback was started from, in its original order (used when shuffle is turned off).
    @ObservationIgnored private var sourceOrder: [Track] = []

    // Audio graph
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let eqNode: AVAudioUnitEQ
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var graphFormat: AVAudioFormat?
    /// Frame the current schedule started from (player sample time is relative to it).
    @ObservationIgnored private var segmentStartFrame: AVAudioFramePosition = 0
    /// Bumped whenever scheduled audio is discarded, so stale completion callbacks are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var configObserver: NSObjectProtocol?

    var current: Track? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        return queue[i]
    }

    var duration: Double { current?.duration ?? 0 }

    var upNext: [Track] {
        guard let i = currentIndex, i + 1 <= queue.count else { return [] }
        return Array(queue[(i + 1)...])
    }

    init(equalizer: Equalizer) {
        eqNode = equalizer.node

        let d = UserDefaults.standard
        if d.object(forKey: "volume") != nil { volume = d.float(forKey: "volume") }
        shuffle = d.bool(forKey: "shuffle")
        repeatMode = RepeatMode(rawValue: d.string(forKey: "repeat") ?? "") ?? .off

        engine.attach(node)
        engine.attach(eqNode)
        engine.connect(node, to: eqNode, format: nil)
        engine.connect(eqNode, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = volume
        installAnalyzerTap()
        engine.prepare()

        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // Headphones plugged/unplugged, output device changed, etc.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }

        setupRemoteCommands()
    }

    // MARK: Starting playback

    func play(_ tracks: [Track], startingAt start: Track? = nil) {
        guard !tracks.isEmpty else { return }
        sourceOrder = tracks
        let startIndex = start.flatMap { s in tracks.firstIndex(where: { $0.id == s.id }) }

        if shuffle {
            var rest = tracks
            let first = rest.remove(at: startIndex ?? Int.random(in: rest.indices))
            queue = [first] + rest.shuffled()
            load(index: 0)
        } else {
            queue = tracks
            load(index: startIndex ?? 0)
        }
    }

    func playShuffled(_ tracks: [Track]) {
        setShuffle(true)
        play(tracks)
    }

    private func load(index: Int, autoplay: Bool = true) {
        guard queue.indices.contains(index) else { stop(); return }
        let track = queue[index]

        // Skip files that were moved, deleted or can't be decoded.
        guard FileManager.default.fileExists(atPath: track.url.path),
              let newFile = try? AVAudioFile(forReading: track.url) else {
            if index + 1 < queue.count { load(index: index + 1, autoplay: autoplay) } else { stop() }
            return
        }

        discardScheduledAudio()
        connectGraph(for: newFile.processingFormat)
        file = newFile
        formatInfo = Self.describe(newFile, url: track.url)
        currentIndex = index
        currentTime = 0
        schedule(from: 0)

        if autoplay { startOutput() } else { isPlaying = false }
        updateNowPlaying()
    }

    // MARK: Engine plumbing

    private func connectGraph(for format: AVAudioFormat) {
        guard graphFormat != format else { return }
        // Sample rate / channel count changed: rewire with the engine stopped.
        if engine.isRunning { engine.stop() }
        engine.connect(node, to: eqNode, format: format)
        engine.connect(eqNode, to: engine.mainMixerNode, format: format)
        graphFormat = format
        installAnalyzerTap()
    }

    private func installAnalyzerTap() {
        if tapInstalled { eqNode.removeTap(onBus: 0) }
        eqNode.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.tapBlock(for: analyzer))
        tapInstalled = true
    }

    /// Built outside the main actor: the tap runs on an audio thread.
    nonisolated private static func tapBlock(for analyzer: Analyzer) -> AVAudioNodeTapBlock {
        { buffer, _ in analyzer.process(buffer) }
    }

    private static func describe(_ file: AVAudioFile, url: URL) -> String {
        let fmt = file.fileFormat
        let rate = fmt.sampleRate / 1000
        let rateText = rate.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0fKHZ", rate) : String(format: "%.1fKHZ", rate)
        let bits = fmt.streamDescription.pointee.mBitsPerChannel
        let ch = fmt.channelCount
        let chText = ch == 1 ? "MONO" : ch == 2 ? "STEREO" : "\(ch)CH"
        return [url.pathExtension.uppercased(), rateText, bits > 0 ? "\(bits)BIT" : nil, chText]
            .compactMap { $0 }
            .joined(separator: " ")
    }

    private func discardScheduledAudio() {
        generation += 1
        node.stop()
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let file else { return }
        let start = max(0, min(frame, file.length))
        segmentStartFrame = start
        let remaining = file.length - start
        guard remaining > 0 else { return }

        let gen = generation
        node.scheduleSegment(
            file, startingFrame: start, frameCount: AVAudioFrameCount(remaining), at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                self.trackFinished()
            }
        }
    }

    private func startOutput() {
        if !engine.isRunning {
            do { try engine.start() } catch {
                print("Cadence: audio engine failed to start: \(error)")
                isPlaying = false
                return
            }
        }
        node.play()
        isPlaying = true
    }

    private func tick() {
        guard isPlaying, let file,
              let renderTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: renderTime) else { return }
        let seconds = Double(segmentStartFrame + playerTime.sampleTime) / file.processingFormat.sampleRate
        if seconds.isFinite { currentTime = min(max(seconds, 0), duration > 0 ? duration : seconds) }
    }

    private func handleConfigurationChange() {
        // The system stopped the engine; rebuild the graph and resume where we were.
        let wasPlaying = isPlaying
        if let format = graphFormat {
            engine.connect(node, to: eqNode, format: format)
            engine.connect(eqNode, to: engine.mainMixerNode, format: format)
        }
        installAnalyzerTap()
        guard let file else { return }
        discardScheduledAudio()
        schedule(from: AVAudioFramePosition(currentTime * file.processingFormat.sampleRate))
        if wasPlaying { startOutput() }
    }

    // MARK: Transport

    func resume() {
        guard current != nil, file != nil else { return }
        startOutput()
        updateNowPlaying()
    }

    func pause() {
        node.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func togglePlayPause() { isPlaying ? pause() : resume() }

    func next() {
        guard let i = currentIndex else { return }
        if i + 1 < queue.count {
            load(index: i + 1)
        } else if repeatMode == .all, !queue.isEmpty {
            if shuffle { queue.shuffle() }
            load(index: 0)
        } else {
            stop()
        }
    }

    func previous() {
        guard let i = currentIndex else { return }
        if currentTime > 3 || i == 0 {
            seek(to: 0)
        } else {
            load(index: i - 1)
        }
    }

    /// The STOP key: pause and rewind to the start of the song.
    func stopAndRewind() {
        guard current != nil else { return }
        pause()
        seek(to: 0)
    }

    func stop() {
        discardScheduledAudio()
        if engine.isRunning { engine.stop() }
        analyzer.reset()
        formatInfo = ""
        file = nil
        isPlaying = false
        currentIndex = nil
        currentTime = 0
        queue = []
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        guard let file else { return }
        let frame = AVAudioFramePosition(max(0, seconds) * file.processingFormat.sampleRate)
        if frame >= file.length {
            trackFinished()
            return
        }
        discardScheduledAudio()
        schedule(from: frame)
        currentTime = max(0, seconds)
        if isPlaying { startOutput() }
        updateNowPlaying()
    }

    private func trackFinished() {
        if repeatMode == .one {
            seek(to: 0)
        } else {
            next()
        }
    }

    // MARK: Settings

    func setVolume(_ value: Float) {
        volume = max(0, min(1, value))
        engine.mainMixerNode.outputVolume = volume
        UserDefaults.standard.set(volume, forKey: "volume")
    }

    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        UserDefaults.standard.set(on, forKey: "shuffle")

        guard let i = currentIndex, let cur = current else { return }
        let played = Array(queue[...i])
        if on {
            queue = played + upNext.shuffled()
        } else if let p = sourceOrder.firstIndex(where: { $0.id == cur.id }) {
            queue = played + Array(sourceOrder[(p + 1)...])
        }
    }

    func toggleShuffle() { setShuffle(!shuffle) }

    func setRepeat(_ mode: RepeatMode) {
        repeatMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "repeat")
    }

    func cycleRepeat() { setRepeat(repeatMode.next) }

    // MARK: Queue editing

    func playNext(_ tracks: [Track]) {
        guard let i = currentIndex else { play(tracks); return }
        queue.insert(contentsOf: tracks, at: i + 1)
    }

    func addToQueue(_ tracks: [Track]) {
        guard currentIndex != nil else { play(tracks); return }
        queue.append(contentsOf: tracks)
    }

    func jump(toUpNextOffset offset: Int) {
        guard let i = currentIndex else { return }
        load(index: i + 1 + offset)
    }

    func removeFromUpNext(at offsets: IndexSet) {
        guard let i = currentIndex else { return }
        queue.remove(atOffsets: IndexSet(offsets.map { $0 + i + 1 }))
    }

    func moveUpNext(from offsets: IndexSet, to destination: Int) {
        guard let i = currentIndex else { return }
        let base = i + 1
        queue.move(fromOffsets: IndexSet(offsets.map { $0 + base }), toOffset: destination + base)
    }

    func clearUpNext() {
        guard let i = currentIndex, i + 1 < queue.count else { return }
        queue.removeSubrange((i + 1)..<queue.count)
    }

    // MARK: Media keys & Control Center

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.seek(to: t) }
            return .success
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let t = current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: t.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let image = ArtworkCache.shared.image(for: t.artworkKey) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }
}
