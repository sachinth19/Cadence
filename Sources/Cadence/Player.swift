import SwiftUI
import Accelerate
import AppKit
import AVFoundation
import CoreAudio
import MediaPlayer
import Observation

/// Playback engine, queue, shuffle/repeat, media keys and Now Playing.
///
/// Audio graph: two file players (for crossfades) → mixer → time-pitch (speed) → even-volume gain
/// → EQ → limiter → balance → output.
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
    /// "HI-RES", "LOSSLESS" or nil, for the current song.
    private(set) var qualityBadge: String?
    /// The output device's sample rate while Match Sample Rate / Bit-Perfect is on.
    private(set) var outputRate: Double?

    /// Playback speed, 0.5…2.0. Pitch is preserved.
    private(set) var rate: Float = 1
    /// −1 (left) … 0 … +1 (right).
    private(set) var balance: Float = 0
    private(set) var limiterEnabled = true

    /// Seconds of overlap between songs (0 = off).
    private(set) var crossfade: Double = 0
    /// Brings loud and quiet songs to a similar level.
    private(set) var evenVolume = false
    /// Switches the Mac's output to each song's sample rate.
    private(set) var matchSampleRate = false
    /// Matches the sample rate and skips every effect, so samples reach the output unchanged.
    private(set) var bitPerfect = false
    /// Reopen on the same song, position and queue.
    private(set) var resumeOnLaunch = true
    /// Leaves out quiet stretches at the start and end of songs.
    private(set) var skipSilence = false
    /// What's in the current file, for Sound Details.
    private(set) var fileInfo: SoundFileInfo?
    /// Gain Even Volume applies to the current song, in dB.
    private(set) var evenVolumeGain: Float = 0

    /// When set, playback pauses at this time.
    private(set) var sleepDeadline: Date?
    /// When true, playback pauses when the current song ends.
    private(set) var sleepAtEndOfTrack = false

    /// A-B repeat points (seconds) for the current song.
    private(set) var loopStart: Double?
    private(set) var loopEnd: Double?

    /// Called once per song when it has played for half its length (or 4 minutes).
    @ObservationIgnored var onTrackPlayed: ((UUID) -> Void)?
    /// Called when Even Volume has measured a song.
    @ObservationIgnored var onLoudnessMeasured: ((UUID, Float) -> Void)?
    /// Called when the current song changes (nil when playback stops).
    @ObservationIgnored var onCurrentChanged: ((Track?) -> Void)?
    /// Radio and the music player take turns.
    @ObservationIgnored weak var radio: Radio?
    @ObservationIgnored private var countedCurrent = false

    /// Spectrum, waveform and VU levels for the displays (fed by a tap after the EQ).
    let analyzer = Analyzer()
    @ObservationIgnored private var tapInstalled = false

    /// The list playback was started from, in its original order (used when shuffle is turned off).
    @ObservationIgnored private var sourceOrder: [Track] = []

    // Audio graph
    private let engine = AVAudioEngine()
    private let players = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    @ObservationIgnored private var playerFormats: [AVAudioFormat?] = [nil, nil]
    /// Index of the player that holds the current song.
    @ObservationIgnored private var active = 0
    private var node: AVAudioPlayerNode { players[active] }
    private let deckMixer = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let gainNode = AVAudioUnitEQ(numberOfBands: 1)
    private let equalizer: Equalizer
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
    /// Where the song's sound starts and ends (the whole file unless Skip Silence trims it).
    @ObservationIgnored private var startFrame: AVAudioFramePosition = 0
    @ObservationIgnored private var endFrame: AVAudioFramePosition = 0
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
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    // Crossfade
    @ObservationIgnored private var fadingNode: AVAudioPlayerNode?
    @ObservationIgnored private var fadeStart: Date?
    @ObservationIgnored private var fadeLength: Double = 0
    @ObservationIgnored private var fadeTimer: Timer?

    // Even Volume
    @ObservationIgnored private var loudnessCache: [UUID: Float] = [:]
    @ObservationIgnored private var measuring: Set<UUID> = []

    // Sample rate
    /// The device's rate before Cadence changed it, put back when Cadence quits.
    @ObservationIgnored private var originalDeviceRate: (device: AudioDeviceID, rate: Double)?

    // Session
    @ObservationIgnored private var lastSessionSave = Date.distantPast
    @ObservationIgnored private var didRestoreSession = false

    var current: Track? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        return queue[i]
    }

    var duration: Double { current?.duration ?? 0 }

    /// The speed audio actually plays at (bit-perfect skips the speed effect).
    private var effectiveRate: Double { bitPerfect ? 1 : Double(rate) }

    var upNext: [Track] {
        guard let i = currentIndex, i + 1 <= queue.count else { return [] }
        return Array(queue[(i + 1)...])
    }

    init(equalizer: Equalizer) {
        self.equalizer = equalizer
        eqNode = equalizer.node

        let d = UserDefaults.standard
        if d.object(forKey: "volume") != nil { volume = d.float(forKey: "volume") }
        shuffle = d.bool(forKey: "shuffle")
        repeatMode = RepeatMode(rawValue: d.string(forKey: "repeat") ?? "") ?? .off
        if d.object(forKey: "rate") != nil { rate = d.float(forKey: "rate") }
        balance = d.float(forKey: "balance")
        if d.object(forKey: "limiter") != nil { limiterEnabled = d.bool(forKey: "limiter") }
        crossfade = min(max(d.double(forKey: "playback.crossfade"), 0), 12)
        evenVolume = d.bool(forKey: "playback.evenVolume")
        matchSampleRate = d.bool(forKey: "playback.matchSampleRate")
        bitPerfect = d.bool(forKey: "playback.bitPerfect")
        if d.object(forKey: "playback.resume") != nil { resumeOnLaunch = d.bool(forKey: "playback.resume") }
        skipSilence = d.bool(forKey: "playback.skipSilence")

        for unit in players as [AVAudioNode] { engine.attach(unit) }
        for unit in [deckMixer, timePitch, gainNode, eqNode, limiter, balanceMixer] as [AVAudioNode] { engine.attach(unit) }
        gainNode.bands[0].bypass = true
        wireGraph(format: nil)
        engine.mainMixerNode.outputVolume = volume
        timePitch.rate = rate
        balanceMixer.pan = balance
        applyEffectBypass()
        installAnalyzerTap()
        engine.prepare()

        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heartbeat() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // Headphones plugged/unplugged, output device changed, sample rate changed, etc.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.saveSession()
                self?.restoreDeviceRate()
            }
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
        matchDeviceRate(to: newFile.processingFormat.sampleRate)
        connectGraph(for: newFile.processingFormat)
        becomeCurrent(index: index, file: newFile)
        node.volume = 1
        schedule(from: startFrame)

        if autoplay { startOutput() } else { isPlaying = false }
        updateNowPlaying()
        saveSession()
    }

    /// Bookkeeping shared by a normal load and a crossfade.
    private func becomeCurrent(index: Int, file newFile: AVAudioFile) {
        let track = queue[index]
        file = newFile
        formatInfo = Self.describe(newFile, url: track.url)
        qualityBadge = Self.quality(of: newFile)
        fileInfo = SoundFileInfo(file: newFile, url: track.url, duration: track.duration)
        let bounds = skipSilence ? Self.silenceBounds(of: track.url) : nil
        startFrame = bounds?.start ?? 0
        endFrame = bounds?.end ?? newFile.length
        currentIndex = index
        currentTime = Double(startFrame) / newFile.processingFormat.sampleRate
        countedCurrent = false
        loopStart = nil
        loopEnd = nil
        applyLoudness(for: track)
        prepareLoudness(for: upNext.first)
        onCurrentChanged?(track)
    }

    /// The last frame to play: the file's end, or where its sound ends with Skip Silence.
    private var songEnd: AVAudioFramePosition {
        guard let file else { return 0 }
        return endFrame > 0 ? min(endFrame, file.length) : file.length
    }

    /// Finds where sound begins in the first 15 seconds and ends in the last 20.
    /// Nil when there's nothing worth trimming (less than half a second at either end).
    nonisolated static func silenceBounds(of url: URL) -> (start: AVAudioFramePosition, end: AVAudioFramePosition)? {
        guard let f = try? AVAudioFile(forReading: url) else { return nil }
        let rate = f.processingFormat.sampleRate
        let length = f.length
        guard length > AVAudioFramePosition(rate * 30) else { return nil }
        let threshold: Float = 0.0032   // about −50 dBFS
        let chunk: AVAudioFrameCount = 8192
        guard let buffer = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) else { return nil }
        let channels = Int(f.processingFormat.channelCount)

        /// Index of the first (or last) frame in the buffer above the threshold.
        func loud(first: Bool) -> Int? {
            guard let data = buffer.floatChannelData else { return nil }
            let n = Int(buffer.frameLength)
            var peak: Float = 0
            for c in 0..<channels {
                var m: Float = 0
                vDSP_maxmgv(data[c], 1, &m, vDSP_Length(n))
                peak = max(peak, m)
            }
            guard peak > threshold else { return nil }
            let range = first ? Array(0..<n) : Array((0..<n).reversed())
            for i in range where (0..<channels).contains(where: { abs(data[$0][i]) > threshold }) { return i }
            return nil
        }

        var start: AVAudioFramePosition = 0
        let startLimit = AVAudioFramePosition(rate * 15)
        while f.framePosition < startLimit {
            let at = f.framePosition
            do { try f.read(into: buffer, frameCount: chunk) } catch { break }
            if buffer.frameLength == 0 { break }
            if let i = loud(first: true) {
                start = at + AVAudioFramePosition(i)
                break
            }
        }
        start = max(0, start - AVAudioFramePosition(rate * 0.05))
        if start < AVAudioFramePosition(rate * 0.5) { start = 0 }

        var end = length
        var last: AVAudioFramePosition?
        f.framePosition = max(0, length - AVAudioFramePosition(rate * 20))
        while f.framePosition < length {
            let at = f.framePosition
            do { try f.read(into: buffer, frameCount: chunk) } catch { break }
            if buffer.frameLength == 0 { break }
            if let i = loud(first: false) { last = at + AVAudioFramePosition(i) }
        }
        if let last { end = min(length, last + AVAudioFramePosition(rate * 0.25)) }
        if length - end < AVAudioFramePosition(rate * 0.5) { end = length }

        guard start > 0 || end < length, end > start + AVAudioFramePosition(rate * 5) else { return nil }
        return (start, end)
    }

    // MARK: Engine plumbing

    private func connectGraph(for format: AVAudioFormat) {
        guard graphFormat != format || playerFormats[active] != format else { return }
        // Sample rate / channel count changed: rewire with the engine stopped.
        if engine.isRunning { engine.stop() }
        playerFormats[active] = format
        wireGraph(format: format)
        graphFormat = format
        installAnalyzerTap()
    }

    private func wireGraph(format: AVAudioFormat?) {
        for (i, player) in players.enumerated() {
            engine.connect(player, to: deckMixer, fromBus: 0, toBus: i, format: playerFormats[i] ?? format)
        }
        engine.connect(deckMixer, to: timePitch, format: format)
        engine.connect(timePitch, to: gainNode, format: format)
        engine.connect(gainNode, to: eqNode, format: format)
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

    private static func quality(of file: AVAudioFile) -> String? {
        let asbd = file.fileFormat.streamDescription.pointee
        let lossless = [kAudioFormatLinearPCM, kAudioFormatFLAC, kAudioFormatAppleLossless].contains(asbd.mFormatID)
        guard lossless else { return nil }
        var bits = asbd.mBitsPerChannel
        if bits == 0, asbd.mFormatID == kAudioFormatFLAC || asbd.mFormatID == kAudioFormatAppleLossless {
            switch asbd.mFormatFlags {
            case 2: bits = 20
            case 3: bits = 24
            case 4: bits = 32
            default: bits = 16
            }
        }
        return file.fileFormat.sampleRate > 48_000 || bits > 16 ? "HI-RES" : "LOSSLESS"
    }

    /// Stops the current player (and any crossfade) and invalidates its pending callbacks.
    private func discardScheduledAudio() {
        finishCrossfade()
        generation += 1
        node.stop()
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let file else { return }
        let end = songEnd
        let start = max(0, min(frame, end))
        segmentStartFrame = start
        let remaining = end - start
        _ = file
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
        radio?.stop()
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

    /// Runs 4× a second: position, crossfade, A-B loop, play counting, sleep timer, session saving.
    private func heartbeat() {
        if let deadline = sleepDeadline, Date() >= deadline {
            sleepDeadline = nil
            if isPlaying { pause() }
            radio?.pause()
        }

        if current != nil, Date().timeIntervalSince(lastSessionSave) > 10 { saveSession() }

        guard isPlaying, let file else { return }
        let end = songEnd
        let fileSeconds = Double(end) / file.processingFormat.sampleRate

        // Last-resort end-of-song check by the clock: if more time has passed than is left in
        // the song (allowing for speed), move on even if the engine never reports the end.
        if let started = runStartedAt {
            let elapsed = Date().timeIntervalSince(started) * effectiveRate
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
        if framesPlayed >= end {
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

        if canCrossfade, fadingNode == nil {
            let remaining = (fileSeconds - seconds) / effectiveRate
            if remaining > 0.4, remaining <= crossfade {
                startCrossfade(over: remaining)
            }
        }
    }

    private func handleConfigurationChange() {
        // The system stopped the engine; rebuild the graph and resume where we were.
        let wasPlaying = isPlaying
        finishCrossfade()
        wireGraph(format: graphFormat)
        installAnalyzerTap()
        updateOutputRate()
        guard let file else { return }
        discardScheduledAudio()
        schedule(from: AVAudioFramePosition(currentTime * file.processingFormat.sampleRate))
        if wasPlaying { startOutput() }
    }

    // MARK: Crossfade

    private var canCrossfade: Bool {
        guard crossfade > 0, !bitPerfect, repeatMode != .one, !sleepAtEndOfTrack, loopEnd == nil,
              let i = currentIndex else { return false }
        return i + 1 < queue.count
    }

    /// Starts the next song on the other player and fades between the two.
    private func startCrossfade(over seconds: Double) {
        guard let i = currentIndex, i + 1 < queue.count else { return }
        let nextIndex = i + 1
        let track = queue[nextIndex]
        guard FileManager.default.fileExists(atPath: track.url.path),
              let newFile = try? AVAudioFile(forReading: track.url) else { return }
        let format = newFile.processingFormat
        // A sample-rate switch can't happen mid-fade; such songs change over normally.
        if matchSampleRate, let current = graphFormat, current.sampleRate != format.sampleRate { return }

        let outgoing = node
        let incomingIndex = 1 - active
        let incoming = players[incomingIndex]
        incoming.stop()
        if playerFormats[incomingIndex] != format {
            engine.connect(incoming, to: deckMixer, fromBus: 0, toBus: incomingIndex, format: format)
            playerFormats[incomingIndex] = format
        }
        incoming.volume = 0

        // The outgoing song's end callback now belongs to an old generation and is ignored.
        generation += 1
        active = incomingIndex
        becomeCurrent(index: nextIndex, file: newFile)
        schedule(from: startFrame)
        incoming.play()
        runStartedAt = Date()
        runStartPosition = currentTime
        updateNowPlaying()
        saveSession()

        fadingNode = outgoing
        fadeStart = Date()
        fadeLength = max(seconds, 0.5)
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCrossfade() }
        }
        RunLoop.main.add(t, forMode: .common)
        fadeTimer = t
    }

    private func updateCrossfade() {
        guard let outgoing = fadingNode, let start = fadeStart else {
            finishCrossfade()
            return
        }
        let t = min(1, Date().timeIntervalSince(start) / fadeLength)
        // Equal-power curves keep the overall level steady through the overlap.
        node.volume = Float(sin(t * .pi / 2))
        outgoing.volume = Float(cos(t * .pi / 2))
        if t >= 1 { finishCrossfade() }
    }

    /// Ends a crossfade at once: the outgoing song stops and the current one plays at full level.
    private func finishCrossfade() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        if let outgoing = fadingNode {
            outgoing.stop()
            outgoing.volume = 1
        }
        fadingNode = nil
        fadeStart = nil
        node.volume = 1
    }

    // MARK: Transport

    func resume() {
        if let radio, radio.isActive {
            radio.resume()
            return
        }
        guard current != nil, file != nil else { return }
        startOutput()
        updateNowPlaying()
    }

    func pause() {
        finishCrossfade()
        node.pause()
        isPlaying = false
        runStartedAt = nil
        updateNowPlaying()
        saveSession()
    }

    func togglePlayPause() {
        if let radio, radio.isActive {
            radio.togglePlayPause()
            return
        }
        isPlaying ? pause() : resume()
    }

    /// Pause from a media key or Control Center: the radio if it's on, else the music.
    func pauseAnything() {
        if let radio, radio.isActive { radio.pause() } else { pause() }
    }

    /// Before a radio station starts.
    func pauseForRadio() {
        if isPlaying { pause() }
    }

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
        qualityBadge = nil
        file = nil
        isPlaying = false
        currentIndex = nil
        currentTime = 0
        queue = []
        fileInfo = nil
        updateNowPlaying()
        saveSession()
        onCurrentChanged?(nil)
    }

    func seek(to seconds: Double) {
        guard let file else { return }
        let frame = AVAudioFramePosition(max(0, seconds) * file.processingFormat.sampleRate)
        if frame >= songEnd {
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
            seek(to: file.map { Double(startFrame) / $0.processingFormat.sampleRate } ?? 0)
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
        balanceMixer.pan = bitPerfect ? 0 : balance
        UserDefaults.standard.set(balance, forKey: "balance")
    }

    func setLimiterEnabled(_ on: Bool) {
        limiterEnabled = on
        applyEffectBypass()
        UserDefaults.standard.set(on, forKey: "limiter")
    }

    func setVolume(_ value: Float) {
        volume = max(0, min(1, value))
        engine.mainMixerNode.outputVolume = volume
        radio?.setVolume(volume)
        UserDefaults.standard.set(volume, forKey: "volume")
    }

    func setCrossfade(_ seconds: Double) {
        crossfade = min(max(seconds, 0), 12).rounded()
        UserDefaults.standard.set(crossfade, forKey: "playback.crossfade")
    }

    func setEvenVolume(_ on: Bool) {
        evenVolume = on
        UserDefaults.standard.set(on, forKey: "playback.evenVolume")
        if let track = current { applyLoudness(for: track) } else { setGain(0) }
    }

    func setMatchSampleRate(_ on: Bool) {
        matchSampleRate = on
        UserDefaults.standard.set(on, forKey: "playback.matchSampleRate")
        refreshOutputRate()
    }

    func setBitPerfect(_ on: Bool) {
        bitPerfect = on
        UserDefaults.standard.set(on, forKey: "playback.bitPerfect")
        if on { finishCrossfade() }
        applyEffectBypass()
        if let track = current { applyLoudness(for: track) }
        if isPlaying {
            runStartedAt = Date()
            runStartPosition = currentTime
        }
        refreshOutputRate()
    }

    func setSkipSilence(_ on: Bool) {
        skipSilence = on
        UserDefaults.standard.set(on, forKey: "playback.skipSilence")
    }

    func setResumeOnLaunch(_ on: Bool) {
        resumeOnLaunch = on
        UserDefaults.standard.set(on, forKey: "playback.resume")
    }

    /// In bit-perfect mode every effect is skipped; otherwise each follows its own setting.
    private func applyEffectBypass() {
        timePitch.bypass = bitPerfect
        gainNode.bypass = bitPerfect
        limiter.bypass = bitPerfect || !limiterEnabled
        balanceMixer.pan = bitPerfect ? 0 : balance
        equalizer.setForcedBypass(bitPerfect)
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

    // MARK: Even Volume

    private func applyLoudness(for track: Track) {
        guard evenVolume, !bitPerfect else {
            setGain(0)
            return
        }
        if let loudness = loudnessCache[track.id] ?? track.loudness {
            setGain(Loudness.gain(for: loudness))
        } else {
            setGain(0)
            measureLoudness(of: track)
        }
    }

    private func setGain(_ db: Float) {
        gainNode.globalGain = db
        evenVolumeGain = db
    }

    /// Measures the next song ahead of time so its level is right from the first second.
    private func prepareLoudness(for track: Track?) {
        guard evenVolume, let track, loudnessCache[track.id] == nil, track.loudness == nil else { return }
        measureLoudness(of: track)
    }

    private func measureLoudness(of track: Track) {
        guard measuring.insert(track.id).inserted else { return }
        let id = track.id
        let url = track.url
        Task.detached(priority: .utility) { [weak self] in
            let value = Loudness.measure(url)
            await self?.loudnessMeasured(id: id, value: value)
        }
    }

    private func loudnessMeasured(id: UUID, value: Float?) {
        measuring.remove(id)
        guard let value else { return }
        loudnessCache[id] = value
        onLoudnessMeasured?(id, value)
        if current?.id == id, evenVolume, !bitPerfect {
            setGain(Loudness.gain(for: value))
        }
    }

    // MARK: Output sample rate

    /// Switches the output device to the song's rate when Match Sample Rate or Bit-Perfect is on.
    private func matchDeviceRate(to songRate: Double) {
        guard matchSampleRate || bitPerfect, let device = AudioOutput.defaultDevice() else {
            outputRate = nil
            return
        }
        if originalDeviceRate == nil || originalDeviceRate?.device != device,
           let rate = AudioOutput.sampleRate(of: device) {
            originalDeviceRate = (device, rate)
        }
        if let target = AudioOutput.bestRate(for: songRate, on: device) {
            AudioOutput.setSampleRate(target, on: device)
        }
        outputRate = AudioOutput.sampleRate(of: device)
    }

    private func updateOutputRate() {
        guard matchSampleRate || bitPerfect, let device = AudioOutput.defaultDevice() else {
            outputRate = nil
            return
        }
        outputRate = AudioOutput.sampleRate(of: device)
    }

    private func refreshOutputRate() {
        if matchSampleRate || bitPerfect, let file {
            matchDeviceRate(to: file.processingFormat.sampleRate)
        } else {
            restoreDeviceRate()
            outputRate = nil
        }
    }

    private func restoreDeviceRate() {
        guard let original = originalDeviceRate else { return }
        AudioOutput.setSampleRate(original.rate, on: original.device)
        originalDeviceRate = nil
    }

    // MARK: Session

    private struct Session: Codable {
        var queue: [UUID]
        var source: [UUID]
        var index: Int
        var time: Double
    }

    /// Remembers the queue, song and position so the next launch can pick up from here.
    func saveSession() {
        lastSessionSave = Date()
        let d = UserDefaults.standard
        guard let i = currentIndex, !queue.isEmpty else {
            d.removeObject(forKey: "playback.session")
            return
        }
        let session = Session(queue: queue.map(\.id), source: sourceOrder.map(\.id), index: i, time: currentTime)
        if let data = try? JSONEncoder().encode(session) { d.set(data, forKey: "playback.session") }
    }

    /// Reopens the last session, paused. Call once, after the library has loaded.
    func restoreSession(tracksByID: [UUID: Track]) {
        guard !didRestoreSession else { return }
        didRestoreSession = true
        guard resumeOnLaunch, current == nil,
              let data = UserDefaults.standard.data(forKey: "playback.session"),
              let session = try? JSONDecoder().decode(Session.self, from: data),
              session.queue.indices.contains(session.index) else { return }
        let currentID = session.queue[session.index]
        let restored = session.queue.compactMap { tracksByID[$0] }
        guard let index = restored.firstIndex(where: { $0.id == currentID }) else { return }
        queue = restored
        sourceOrder = session.source.compactMap { tracksByID[$0] }
        if sourceOrder.isEmpty { sourceOrder = restored }
        load(index: index, autoplay: false)
        if session.time > 1, session.time < restored[index].duration - 2 {
            seek(to: session.time)
        }
    }

    // MARK: Queue editing

    func playNext(_ tracks: [Track]) {
        guard let i = currentIndex else { play(tracks); return }
        queue.insert(contentsOf: tracks, at: i + 1)
        prepareLoudness(for: tracks.first)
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

    /// Keeps queued copies in step after the library edits a song's details.
    func refresh(from tracksByID: [UUID: Track]) {
        var changed = false
        for i in queue.indices {
            if let fresh = tracksByID[queue[i].id], fresh != queue[i] {
                queue[i] = fresh
                changed = true
            }
        }
        if changed { updateNowPlaying() }
    }

    // MARK: Media keys & Control Center

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pauseAnything() }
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
        if radio?.isActive == true { return }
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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? effectiveRate : 0.0,
        ]
        if let image = ArtworkCache.shared.image(for: t.artworkKey) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }
}

/// What's in a music file, for Sound Details.
struct SoundFileInfo: Equatable {
    let codec: String
    let sampleRate: Double
    let bits: Int
    let channels: Int
    let bytes: Int64
    /// kbit/s, worked out from the file size and length.
    let bitrate: Int

    init(file: AVAudioFile, url: URL, duration: Double) {
        let asbd = file.fileFormat.streamDescription.pointee
        switch asbd.mFormatID {
        case kAudioFormatLinearPCM: codec = url.pathExtension.lowercased().hasPrefix("aif") ? "AIFF (PCM)" : "WAV (PCM)"
        case kAudioFormatFLAC: codec = "FLAC"
        case kAudioFormatAppleLossless: codec = "Apple Lossless (ALAC)"
        case kAudioFormatMPEGLayer3: codec = "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: codec = "AAC"
        case kAudioFormatOpus: codec = "Opus"
        default: codec = url.pathExtension.uppercased()
        }
        sampleRate = file.fileFormat.sampleRate
        var b = Int(asbd.mBitsPerChannel)
        if b == 0, asbd.mFormatID == kAudioFormatFLAC || asbd.mFormatID == kAudioFormatAppleLossless {
            b = [1: 16, 2: 20, 3: 24, 4: 32][Int(asbd.mFormatFlags)] ?? 16
        }
        bits = b
        channels = Int(file.fileFormat.channelCount)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        bytes = size
        bitrate = duration > 0 ? Int(Double(size) * 8 / duration / 1000) : 0
    }
}
