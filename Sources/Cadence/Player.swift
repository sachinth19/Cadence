import SwiftUI
import AVFoundation
import MediaPlayer
import Observation

/// Playback engine, queue, shuffle/repeat, media keys and Now Playing.
///
/// Audio graph: file player → time-pitch (speed) → EQ → limiter → balance → output.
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

    /// Playback speed, 0.5…2.0. Pitch is preserved.
    private(set) var rate: Float = 1
    /// −1 (left) … 0 … +1 (right).
    private(set) var balance: Float = 0
    private(set) var limiterEnabled = true

    /// When set, playback pauses at this time.
    private(set) var sleepDeadline: Date?
    /// When true, playback pauses when the current song ends.
    private(set) var sleepAtEndOfTrack = false

    /// A-B repeat points (seconds) for the current song.
    private(set) var loopStart: Double?
    private(set) var loopEnd: Double?

    /// Called once per song when it has played for half its length (or 4 minutes).
    @ObservationIgnored var onTrackPlayed: ((UUID) -> Void)?
    @ObservationIgnored private var countedCurrent = false

    /// Spectrum + VU levels for the retro displays (fed by a tap after the EQ).
    let analyzer = Analyzer()
    @ObservationIgnored private var tapInstalled = false

    /// The list playback was started from, in its original order (used when shuffle is turned off).
    @ObservationIgnored private var sourceOrder: [Track] = []

    // Audio graph
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eqNode: AVAudioUnitEQ
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    private let balanceMixer = AVAudioMixerNode()
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var graphFormat: AVAudioFormat?
    /// Frame the current schedule started from (player sample time is relative to it).
    @ObservationIgnored private var segmentStartFrame: AVAudioFramePosition = 0
    /// Bumped whenever scheduled audio is discarded, so stale completion callbacks are ignored.
    @ObservationIgnored private var generation = 0
    /// The generation whose end has already been handled, so a song only "finishes" once.
    @ObservationIgnored private var finishedGeneration = -1
    /// Wall-clock record of the current playing stretch: when it started and the song position then.
    /// Used as a last-resort end-of-song check that doesn't depend on the audio engine.
    @ObservationIgnored private var runStartedAt: Date?
    @ObservationIgnored private var runStartPosition: Double = 0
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
        if d.object(forKey: "rate") != nil { rate = d.float(forKey: "rate") }
        balance = d.float(forKey: "balance")
        if d.object(forKey: "limiter") != nil { limiterEnabled = d.bool(forKey: "limiter") }

        for unit in [node, timePitch, eqNode, limiter, balanceMixer] as [AVAudioNode] { engine.attach(unit) }
        wireGraph(format: nil)
        engine.mainMixerNode.outputVolume = volume
        timePitch.rate = rate
        balanceMixer.pan = balance
        limiter.bypass = !limiterEnabled
        installAnalyzerTap()
        engine.prepare()

        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heartbeat() }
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
        countedCurrent = false
        loopStart = nil
        loopEnd = nil
        schedule(from: 0)

        if autoplay { startOutput() } else { isPlaying = false }
        updateNowPlaying()
    }

    // MARK: Engine plumbing

    private func connectGraph(for format: AVAudioFormat) {
        guard graphFormat != format else { return }
        // Sample rate / channel count changed: rewire with the engine stopped.
        if engine.isRunning { engine.stop() }
        wireGraph(format: format)
        graphFormat = format
        installAnalyzerTap()
    }

    private func wireGraph(format: AVAudioFormat?) {
        engine.connect(node, to: timePitch, format: format)
        engine.connect(timePitch, to: eqNode, format: format)
        engine.connect(eqNode, to: limiter, format: format)
        engine.connect(limiter, to: balanceMixer, format: format)
        engine.connect(balanceMixer, to: engine.mainMixerNode, format: format)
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
            Task { @MainActor in self?.finishCurrentSong(generation: gen) }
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
        runStartedAt = Date()
        runStartPosition = currentTime
    }

    /// Runs 4× a second: position, A-B loop, play counting, sleep timer.
    private func heartbeat() {
        if let deadline = sleepDeadline, Date() >= deadline {
            sleepDeadline = nil
            if isPlaying { pause() }
        }

        guard isPlaying, let file else { return }
        let fileSeconds = Double(file.length) / file.processingFormat.sampleRate

        // Last-resort end-of-song check by the clock: if more time has passed than is left in
        // the song (allowing for speed), move on even if the engine never reports the end.
        if let started = runStartedAt {
            let elapsed = Date().timeIntervalSince(started) * Double(rate)
            if runStartPosition + elapsed >= fileSeconds + 0.75 {
                finishCurrentSong(generation: generation)
                return
            }
        }

        guard let renderTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: renderTime) else { return }
        // Backup end-of-song check: the engine's "finished" callback can arrive late or not at all
        // when effects (speed, limiter) sit after the player, so also watch the position.
        let framesPlayed = segmentStartFrame + playerTime.sampleTime
        if framesPlayed >= file.length {
            finishCurrentSong(generation: generation)
            return
        }
        let seconds = Double(framesPlayed) / file.processingFormat.sampleRate
        guard seconds.isFinite else { return }
        currentTime = min(max(seconds, 0), duration > 0 ? duration : seconds)

        if let a = loopStart, let b = loopEnd, currentTime >= b {
            seek(to: a)
            return
        }

        if !countedCurrent, let id = current?.id, duration > 0, currentTime >= min(duration * 0.5, 240) {
            countedCurrent = true
            onTrackPlayed?(id)
        }
    }

    private func handleConfigurationChange() {
        // The system stopped the engine; rebuild the graph and resume where we were.
        let wasPlaying = isPlaying
        wireGraph(format: graphFormat)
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
        runStartedAt = nil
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
            finishCurrentSong(generation: generation)
            return
        }
        discardScheduledAudio()
        schedule(from: frame)
        currentTime = max(0, seconds)
        if isPlaying { startOutput() }
        updateNowPlaying()
    }

    /// Jumps forward or back by `seconds` within the current song.
    func skip(by seconds: Double) {
        guard current != nil else { return }
        seek(to: min(max(currentTime + seconds, 0), max(duration - 0.5, 0)))
    }

    /// Called by the engine callback and by the position check; acts once per scheduled song.
    private func finishCurrentSong(generation gen: Int) {
        guard gen == generation, finishedGeneration != gen else { return }
        finishedGeneration = gen
        trackFinished()
    }

    private func trackFinished() {
        if sleepAtEndOfTrack {
            sleepAtEndOfTrack = false
            if let i = currentIndex, i + 1 < queue.count {
                load(index: i + 1, autoplay: false)
            } else {
                pause()
                seek(to: 0)
            }
            return
        }
        if repeatMode == .one {
            seek(to: 0)
        } else {
            next()
        }
    }

    // MARK: Sleep timer

    /// Pause after `minutes`, or cancel with nil.
    func setSleepTimer(minutes: Int?) {
        sleepAtEndOfTrack = false
        sleepDeadline = minutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
    }

    func setSleepAtEndOfTrack() {
        sleepDeadline = nil
        sleepAtEndOfTrack = true
    }

    var sleepTimerActive: Bool { sleepDeadline != nil || sleepAtEndOfTrack }

    // MARK: A-B repeat

    /// First call marks A, second marks B (and starts looping), third clears.
    func cycleABRepeat() {
        guard current != nil else { return }
        if loopStart == nil {
            loopStart = currentTime
        } else if loopEnd == nil {
            guard let a = loopStart, currentTime > a + 0.5 else { return }
            loopEnd = currentTime
            seek(to: a)
        } else {
            clearABRepeat()
        }
    }

    func clearABRepeat() {
        loopStart = nil
        loopEnd = nil
    }

    // MARK: Settings

    func setRate(_ value: Float) {
        rate = min(max(value, 0.5), 2)
        timePitch.rate = rate
        if isPlaying {
            runStartedAt = Date()
            runStartPosition = currentTime
        }
        UserDefaults.standard.set(rate, forKey: "rate")
        updateNowPlaying()
    }

    func setBalance(_ value: Float) {
        balance = min(max(value, -1), 1)
        if abs(balance) < 0.03 { balance = 0 }
        balanceMixer.pan = balance
        UserDefaults.standard.set(balance, forKey: "balance")
    }

    func setLimiterEnabled(_ on: Bool) {
        limiterEnabled = on
        limiter.bypass = !on
        UserDefaults.standard.set(on, forKey: "limiter")
    }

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
        c.skipForwardCommand.preferredIntervals = [10]
        c.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: 10) }
            return .success
        }
        c.skipBackwardCommand.preferredIntervals = [10]
        c.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -10) }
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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
        ]
        if let image = ArtworkCache.shared.image(for: t.artworkKey) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }
}
