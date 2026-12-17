import Accelerate
import AVFoundation
import CoreAudio

/// Reads and changes the sample rate of the Mac's current output device.
enum AudioOutput {
    static func defaultDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    /// e.g. "MacBook Air Speakers" or the name of a USB DAC.
    static func name(of device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name)
        guard status == noErr, let value = name?.takeRetainedValue() else { return nil }
        return value as String
    }

    static func sampleRate(of device: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate)
        return status == noErr && rate > 0 ? rate : nil
    }

    static func supportedRates(of device: AudioDeviceID) -> [AudioValueRange] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: count)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ranges) == noErr else { return [] }
        return ranges
    }

    /// The best device rate for a song: the song's own rate if the device has it,
    /// otherwise the highest whole multiple of it (44.1 → 88.2 / 176.4), otherwise nil.
    static func bestRate(for songRate: Double, on device: AudioDeviceID) -> Double? {
        let ranges = supportedRates(of: device)
        func supported(_ r: Double) -> Bool { ranges.contains { r >= $0.mMinimum - 0.5 && r <= $0.mMaximum + 0.5 } }
        if supported(songRate) { return songRate }
        for multiple in [4.0, 2.0] where supported(songRate * multiple) { return songRate * multiple }
        return nil
    }

    @discardableResult
    static func setSampleRate(_ rate: Double, on device: AudioDeviceID) -> Bool {
        if let current = sampleRate(of: device), abs(current - rate) < 0.5 { return true }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = Float64(rate)
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
        return status == noErr
    }
}

/// Measures how loud a whole song is, for Even Volume.
enum Loudness {
    /// Level everything is brought towards, in dBFS (average power of the loud parts).
    static let target: Float = -18

    /// Average power of the song in dBFS, ignoring near-silence. Slow: run it off the main thread.
    static func measure(_ url: URL) -> Float? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let chunk: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        let channels = Int(format.channelCount)
        var total: Double = 0
        var blocks = 0
        // A block of ~0.4 s at 44.1 kHz; quieter blocks than −50 dBFS don't count.
        let block = 16_384
        while file.framePosition < file.length {
            do { try file.read(into: buffer, frameCount: chunk) } catch { break }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let data = buffer.floatChannelData else { break }
            var start = 0
            while start < frames {
                let end = min(start + block, frames)
                var sum: Double = 0
                for c in 0..<channels {
                    var squares: Float = 0
                    vDSP_svesq(data[c].advanced(by: start), 1, &squares, vDSP_Length(end - start))
                    sum += Double(squares)
                }
                let meanSquare = sum / Double((end - start) * max(channels, 1))
                if meanSquare > 1e-5 {
                    total += meanSquare
                    blocks += 1
                }
                start = end
            }
        }
        guard blocks > 0 else { return nil }
        return Float(10 * log10(total / Double(blocks)))
    }

    /// Gain in dB that brings a song of `loudness` to the target, kept within −12…+6 dB.
    static func gain(for loudness: Float) -> Float {
        min(max(target - loudness, -12), 6)
    }
}
