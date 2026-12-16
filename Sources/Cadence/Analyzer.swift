import Accelerate
import AVFoundation

/// Turns the audio stream into spectrum bands and VU levels for the visualizers.
///
/// The audio tap hands us roughly 0.1 s of audio at a time. Each buffer is cut into
/// ~23 ms slices that are analysed separately and queued; the displays take one slice per
/// animation step, so the bars move in time with what you hear instead of jumping 10×/s.
final class Analyzer: @unchecked Sendable {
    static let bandCount = 16
    static let wavePoints = 128

    private struct Slice {
        var bands: [Float]
        var vuL: Float
        var vuR: Float
        var wave: [Float]
    }

    private let lock = NSLock()
    private var pending: [Slice] = []
    private var targetBands = [Float](repeating: 0, count: bandCount)
    private var shownBands = [Float](repeating: 0, count: bandCount)
    private var targetVU: [Float] = [0, 0]
    private var shownVU: [Float] = [0, 0]
    private var targetWave = [Float](repeating: 0, count: wavePoints)
    private var shownWave = [Float](repeating: 0, count: wavePoints)
    private var lastStep: Double = 0
    private let stepInterval = 1.0 / 45

    private let fftSize = 1024
    private let fft: vDSP.FFT<DSPSplitComplex>?
    private let window: [Float]

    init() {
        fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 1024, isHalfWindow: false)
    }

    // MARK: Audio thread

    func process(_ buffer: AVAudioPCMBuffer) {
        // Nothing has drawn a meter for a while (windows hidden, visualizer off): skip the FFT.
        lock.lock()
        let idle = CFAbsoluteTimeGetCurrent() - lastStep > 1
        if idle { pending.removeAll() }
        lock.unlock()
        if idle { return }

        guard let data = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let channels = Int(buffer.format.channelCount)
        let left = UnsafeBufferPointer(start: data[0], count: frames)
        let right = channels > 1 ? UnsafeBufferPointer(start: data[1], count: frames) : left

        // Slices of fftSize frames, analysed one by one.
        let n = fftSize
        var slices: [Slice] = []
        var offset = 0
        while offset + n <= frames && slices.count < 8 {
            let l = UnsafeBufferPointer(rebasing: left[offset..<(offset + n)])
            let r = UnsafeBufferPointer(rebasing: right[offset..<(offset + n)])
            slices.append(Slice(
                bands: spectrum(l, r),
                vuL: Self.vuNorm(vDSP.rootMeanSquare(l)),
                vuR: Self.vuNorm(vDSP.rootMeanSquare(r)),
                wave: Self.waveform(l, r)
            ))
            offset += n
        }
        if slices.isEmpty {
            slices.append(Slice(
                bands: [Float](repeating: 0, count: Self.bandCount),
                vuL: Self.vuNorm(vDSP.rootMeanSquare(left)),
                vuR: Self.vuNorm(vDSP.rootMeanSquare(right)),
                wave: [Float](repeating: 0, count: Self.wavePoints)
            ))
        }

        lock.lock()
        pending.append(contentsOf: slices)
        if pending.count > 12 { pending.removeFirst(pending.count - 12) } // never fall far behind
        lock.unlock()
    }

    /// The slice's shape, averaged down to `wavePoints` values between −1 and 1.
    private static func waveform(_ l: UnsafeBufferPointer<Float>, _ r: UnsafeBufferPointer<Float>) -> [Float] {
        let n = l.count
        let step = max(1, n / wavePoints)
        var out = [Float](repeating: 0, count: wavePoints)
        for k in 0..<wavePoints {
            let start = k * step
            guard start < n else { break }
            let end = min(start + step, n)
            var sum: Float = 0
            for i in start..<end { sum += (l[i] + r[i]) * 0.5 }
            out[k] = sum / Float(end - start)
        }
        return out
    }

    private func spectrum(_ l: UnsafeBufferPointer<Float>, _ r: UnsafeBufferPointer<Float>) -> [Float] {
        var bands = [Float](repeating: 0, count: Self.bandCount)
        guard let fft else { return bands }
        let n = fftSize
        let half = n / 2
        let mono = vDSP.multiply(vDSP.multiply(0.5, vDSP.add(l, r)), window)

        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                mono.withUnsafeBufferPointer { mp in
                    mp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                let input = split
                fft.forward(input: input, output: &split)
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }

        // Log-spaced bands, like a hardware spectrum display.
        for b in 0..<Self.bandCount {
            let lo = max(1, Int(pow(Float(half), Float(b) / Float(Self.bandCount))))
            let hi = max(lo + 1, min(half, Int(pow(Float(half), Float(b + 1) / Float(Self.bandCount)))))
            var peak: Float = 0
            for k in lo..<hi { peak = max(peak, mags[k]) }
            // +1.5 dB per band tilt: music has much less energy up high.
            let db = 20 * log10(peak / Float(n) + 1e-9) + Float(b) * 1.5
            bands[b] = min(max((db + 72) / 62, 0), 1)
        }
        return bands
    }

    // MARK: Main thread (once per animation frame)

    /// Moves the displays one step forward. Several views may read per frame;
    /// this only advances ~45 times a second. Call with the lock held.
    private func advanceIfDue() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastStep >= stepInterval else { return }
        lastStep = now

        if !pending.isEmpty {
            // Catch up a little if we're behind, otherwise take one slice per step.
            let take = pending.count > 6 ? 2 : 1
            var slice = pending.removeFirst()
            if take == 2, !pending.isEmpty {
                let next = pending.removeFirst()
                for i in 0..<Self.bandCount { slice.bands[i] = max(slice.bands[i], next.bands[i]) }
                slice.vuL = max(slice.vuL, next.vuL)
                slice.vuR = max(slice.vuR, next.vuR)
            }
            targetBands = slice.bands
            targetVU = [slice.vuL, slice.vuR]
            targetWave = slice.wave
        } else {
            // No audio arriving (paused/stopped): let everything fall.
            for i in 0..<Self.bandCount { targetBands[i] *= 0.8 }
            targetVU[0] *= 0.85
            targetVU[1] *= 0.85
            for i in 0..<Self.wavePoints { targetWave[i] *= 0.8 }
        }
        for i in 0..<Self.wavePoints {
            shownWave[i] += (targetWave[i] - shownWave[i]) * 0.5
        }

        // Fast attack, slower release: bars jump on a beat and fall back smoothly.
        for i in 0..<Self.bandCount {
            let t = targetBands[i]
            shownBands[i] += (t - shownBands[i]) * (t > shownBands[i] ? 0.75 : 0.22)
        }
        for c in 0..<2 {
            let t = targetVU[c]
            shownVU[c] += (t - shownVU[c]) * (t > shownVU[c] ? 0.45 : 0.15)
        }
    }

    func readBands() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        advanceIfDue()
        return shownBands
    }

    /// The current waveform, `wavePoints` values between −1 and 1.
    func readWaveform() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        advanceIfDue()
        return shownWave
    }

    /// 0 = left, 1 = right. Returns 0…~1.08 on the VU scale (−20 … +3 VU).
    func readVU(_ channel: Int) -> Float {
        lock.lock()
        defer { lock.unlock() }
        advanceIfDue()
        return shownVU[channel]
    }

    func reset() {
        lock.lock()
        pending.removeAll()
        targetBands = [Float](repeating: 0, count: Self.bandCount)
        shownBands = targetBands
        targetVU = [0, 0]
        shownVU = [0, 0]
        targetWave = [Float](repeating: 0, count: Self.wavePoints)
        shownWave = targetWave
        lock.unlock()
    }

    /// Maps RMS to the meter scale with 0 VU ≈ −14 dBFS.
    private static func vuNorm(_ rms: Float) -> Float {
        let dbfs = 20 * log10(max(rms, 1e-6))
        let vu = dbfs + 14
        return min(max((vu + 20) / 23, 0), 1.08)
    }
}
