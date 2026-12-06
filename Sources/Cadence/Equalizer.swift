import AVFoundation
import Observation

struct EQPreset: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let gains: [Float]

    /// Lowers the overall level a bit when bands are boosted, to avoid clipping.
    var suggestedPreamp: Float { -max(0, gains.max() ?? 0) * 0.5 }

    static let flat = EQPreset(name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])

    static let all: [EQPreset] = [
        flat,
        EQPreset(name: "Acoustic",     gains: [4, 4, 3, 1, 1.5, 1.5, 3, 3.5, 3, 2]),
        EQPreset(name: "Bass Booster", gains: [6, 5, 4, 2.5, 1, 0, 0, 0, 0, 0]),
        EQPreset(name: "Bass Reducer", gains: [-6, -5, -4, -2.5, -1, 0, 0, 0, 0, 0]),
        EQPreset(name: "Classical",    gains: [4, 3, 2.5, 2, -1, -1, 0, 2, 3, 3.5]),
        EQPreset(name: "Electronic",   gains: [4.5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        EQPreset(name: "Hip-Hop",      gains: [5, 4.5, 2, 3, -1, -1, 1, -0.5, 1.5, 2.5]),
        EQPreset(name: "Jazz",         gains: [3, 2.5, 1, 1.5, -1, -1, 0, 1, 2, 3]),
        EQPreset(name: "Loudness",     gains: [6, 4, 0, 0, -2, 0, -1, -5, 5, 1]),
        EQPreset(name: "Pop",          gains: [-1, 0, 1.5, 3, 4, 3, 1.5, 0, -1, -1.5]),
        EQPreset(name: "Rock",         gains: [5, 4, 3, 1, -1, -1, 1, 2.5, 3.5, 4.5]),
        EQPreset(name: "Treble Booster", gains: [0, 0, 0, 0, 0, 1, 2.5, 4, 5, 6]),
        EQPreset(name: "Vocal Booster", gains: [-2, -2, -1, 1, 3, 4, 3.5, 2, 0, -1]),
    ]
}

/// 10-band graphic equalizer backed by AVAudioUnitEQ. Settings persist in UserDefaults.
@MainActor
@Observable
final class Equalizer {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let gainRange: ClosedRange<Float> = -12...12
    static let customName = "Custom"

    let node = AVAudioUnitEQ(numberOfBands: 10)

    private(set) var gains: [Float]
    private(set) var preamp: Float
    private(set) var isEnabled: Bool
    private(set) var presetName: String

    init() {
        let d = UserDefaults.standard
        let saved = (d.array(forKey: "eq.gains") as? [Double])?.map(Float.init)
        gains = (saved?.count == 10) ? saved! : EQPreset.flat.gains
        preamp = d.object(forKey: "eq.preamp") != nil ? Float(d.double(forKey: "eq.preamp")) : 0
        isEnabled = d.object(forKey: "eq.enabled") != nil ? d.bool(forKey: "eq.enabled") : true
        presetName = d.string(forKey: "eq.preset") ?? EQPreset.flat.name

        for (i, band) in node.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = Self.frequencies[i]
            band.bandwidth = 1.0 // octaves
            band.bypass = false
        }
        applyToNode()
    }

    static func label(for frequency: Float) -> String {
        frequency >= 1000 ? "\(Int(frequency / 1000))K" : "\(Int(frequency))"
    }

    func setGain(_ gain: Float, band: Int) {
        guard gains.indices.contains(band) else { return }
        gains[band] = clamp(gain)
        node.bands[band].gain = gains[band]
        presetName = Self.customName
        save()
    }

    func setPreamp(_ value: Float) {
        preamp = clamp(value)
        node.globalGain = preamp
        save()
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        node.bypass = !on
        save()
    }

    func apply(_ preset: EQPreset) {
        gains = preset.gains
        preamp = preset.suggestedPreamp
        presetName = preset.name
        applyToNode()
        save()
    }

    func reset() { apply(.flat) }

    private func clamp(_ v: Float) -> Float {
        min(max(v, Self.gainRange.lowerBound), Self.gainRange.upperBound)
    }

    private func applyToNode() {
        for (i, band) in node.bands.enumerated() { band.gain = gains[i] }
        node.globalGain = preamp
        node.bypass = !isEnabled
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(gains.map(Double.init), forKey: "eq.gains")
        d.set(Double(preamp), forKey: "eq.preamp")
        d.set(isEnabled, forKey: "eq.enabled")
        d.set(presetName, forKey: "eq.preset")
    }
}
