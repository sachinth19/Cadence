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

enum EQMode: String, CaseIterable, Identifiable {
    case graphic10, graphic32, parametric
    var id: String { rawValue }

    var title: String {
        switch self {
        case .graphic10: return "10-Band"
        case .graphic32: return "32-Band"
        case .parametric: return "Parametric"
        }
    }
}

/// Filter shapes available in parametric mode.
enum FilterKind: String, Codable, CaseIterable, Identifiable {
    case bell, lowShelf, highShelf, lowPass, highPass, notch
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bell: return "Bell"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        case .notch: return "Notch"
        }
    }

    var avType: AVAudioUnitEQFilterType {
        switch self {
        case .bell: return .parametric
        case .lowShelf: return .lowShelf
        case .highShelf: return .highShelf
        case .lowPass: return .lowPass
        case .highPass: return .highPass
        case .notch: return .bandStop
        }
    }

    /// Pass and notch filters have no gain.
    var usesGain: Bool { self == .bell || self == .lowShelf || self == .highShelf }
}

struct ParametricBand: Identifiable, Codable, Hashable {
    var id = UUID()
    var kind: FilterKind = .bell
    var frequency: Float = 1000
    var gain: Float = 0
    var q: Float = 1
}

/// Graphic (10 or 32 band) and parametric equalizer backed by one AVAudioUnitEQ,
/// plus a bass-boost shelf. Settings persist in UserDefaults.
///
/// Band layout in the AVAudioUnitEQ: 0..<32 graphic, 32..<40 parametric, 40 bass boost.
@MainActor
@Observable
final class Equalizer {
    static let frequencies10: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let frequencies32: [Float] = [
        16, 20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500,
        630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000,
    ]
    static let gainRange: ClosedRange<Float> = -12...12
    static let frequencyRange: ClosedRange<Float> = 20...20000
    static let qRange: ClosedRange<Float> = 0.1...10
    static let maxParametricBands = 8
    static let customName = "Custom"

    private static let graphicSlots = 0..<32
    private static let parametricSlots = 32..<40
    private static let bassSlot = 40

    let node = AVAudioUnitEQ(numberOfBands: 41)

    private(set) var mode: EQMode
    private(set) var gains10: [Float]
    private(set) var gains32: [Float]
    private(set) var parametric: [ParametricBand]
    private(set) var preamp: Float
    private(set) var bassBoost: Float
    private(set) var isEnabled: Bool
    private(set) var presetName: String

    /// Bands of the current graphic mode.
    var frequencies: [Float] { mode == .graphic32 ? Self.frequencies32 : Self.frequencies10 }
    var gains: [Float] { mode == .graphic32 ? gains32 : gains10 }

    init() {
        let d = UserDefaults.standard
        let saved10 = (d.array(forKey: "eq.gains") as? [Double])?.map(Float.init)
        let g10 = (saved10?.count == 10) ? saved10! : EQPreset.flat.gains
        let saved32 = (d.array(forKey: "eq.gains32") as? [Double])?.map(Float.init)
        gains10 = g10
        gains32 = (saved32?.count == 32) ? saved32! : Equalizer.interpolate(g10)
        if let data = d.data(forKey: "eq.parametric"),
           let bands = try? JSONDecoder().decode([ParametricBand].self, from: data) {
            parametric = bands
        } else {
            parametric = Equalizer.defaultParametric
        }
        mode = EQMode(rawValue: d.string(forKey: "eq.mode") ?? "") ?? .graphic10
        preamp = d.object(forKey: "eq.preamp") != nil ? Float(d.double(forKey: "eq.preamp")) : 0
        bassBoost = Float(d.double(forKey: "eq.bass"))
        isEnabled = d.object(forKey: "eq.enabled") != nil ? d.bool(forKey: "eq.enabled") : true
        presetName = d.string(forKey: "eq.preset") ?? EQPreset.flat.name
        applyToNode()
    }

    static func label(for frequency: Float) -> String {
        if frequency >= 1000 {
            let k = frequency / 1000
            return k.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(k))K" : String(format: "%gK", k)
        }
        return frequency.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(frequency))" : String(format: "%g", frequency)
    }

    // MARK: Graphic

    func setMode(_ newMode: EQMode) {
        mode = newMode
        applyToNode()
        save()
    }

    func setGain(_ gain: Float, band: Int) {
        let value = clamp(gain)
        if mode == .graphic32 {
            guard gains32.indices.contains(band) else { return }
            gains32[band] = value
        } else {
            guard gains10.indices.contains(band) else { return }
            gains10[band] = value
        }
        presetName = Self.customName
        applyToNode()
        save()
    }

    func apply(_ preset: EQPreset) {
        gains10 = preset.gains
        gains32 = Self.interpolate(preset.gains)
        preamp = preset.suggestedPreamp
        presetName = preset.name
        applyToNode()
        save()
    }

    func reset() {
        if mode == .parametric {
            parametric = Self.defaultParametric
            preamp = 0
            applyToNode()
            save()
        } else {
            apply(.flat)
        }
        setBassBoost(0)
    }

    // MARK: Parametric

    func updateBand(_ band: ParametricBand) {
        guard let i = parametric.firstIndex(where: { $0.id == band.id }) else { return }
        var b = band
        b.frequency = min(max(b.frequency, Self.frequencyRange.lowerBound), Self.frequencyRange.upperBound)
        b.gain = clamp(b.gain)
        b.q = min(max(b.q, Self.qRange.lowerBound), Self.qRange.upperBound)
        parametric[i] = b
        applyToNode()
        save()
    }

    func addBand() {
        guard parametric.count < Self.maxParametricBands else { return }
        parametric.append(ParametricBand(frequency: 1000))
        applyToNode()
        save()
    }

    func removeBand(_ id: UUID) {
        parametric.removeAll { $0.id == id }
        applyToNode()
        save()
    }

    // MARK: Shared

    func setPreamp(_ value: Float) {
        preamp = clamp(value)
        node.globalGain = preamp
        save()
    }

    func setBassBoost(_ value: Float) {
        bassBoost = min(max(value, 0), 12)
        applyToNode()
        save()
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        node.bypass = !on
        save()
    }

    /// Bandwidth in octaves for a given Q.
    static func bandwidth(forQ q: Float) -> Float {
        let bw = 2 / log(2) * asinh(1 / (2 * q))
        return min(max(bw, 0.05), 5)
    }

    private func clamp(_ v: Float) -> Float {
        min(max(v, Self.gainRange.lowerBound), Self.gainRange.upperBound)
    }

    private func applyToNode() {
        let bands = node.bands
        for slot in Self.graphicSlots {
            let band = bands[slot]
            band.filterType = .parametric
            switch mode {
            case .graphic10 where slot < 10:
                band.frequency = Self.frequencies10[slot]
                band.bandwidth = 1.0
                band.gain = gains10[slot]
                band.bypass = false
            case .graphic32:
                band.frequency = Self.frequencies32[slot]
                band.bandwidth = 1.0 / 3.0
                band.gain = gains32[slot]
                band.bypass = false
            default:
                band.gain = 0
                band.bypass = true
            }
        }
        for (n, slot) in Self.parametricSlots.enumerated() {
            let band = bands[slot]
            if mode == .parametric, n < parametric.count {
                let p = parametric[n]
                band.filterType = p.kind.avType
                band.frequency = p.frequency
                band.bandwidth = Self.bandwidth(forQ: p.q)
                band.gain = p.kind.usesGain ? p.gain : 0
                band.bypass = false
            } else {
                band.gain = 0
                band.bypass = true
            }
        }
        let bass = bands[Self.bassSlot]
        bass.filterType = .lowShelf
        bass.frequency = 90
        bass.gain = bassBoost
        bass.bypass = bassBoost <= 0

        node.globalGain = preamp
        node.bypass = !isEnabled
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "eq.mode")
        d.set(gains10.map(Double.init), forKey: "eq.gains")
        d.set(gains32.map(Double.init), forKey: "eq.gains32")
        if let data = try? JSONEncoder().encode(parametric) { d.set(data, forKey: "eq.parametric") }
        d.set(Double(preamp), forKey: "eq.preamp")
        d.set(Double(bassBoost), forKey: "eq.bass")
        d.set(isEnabled, forKey: "eq.enabled")
        d.set(presetName, forKey: "eq.preset")
    }

    private static let defaultParametric: [ParametricBand] = [
        ParametricBand(kind: .lowShelf, frequency: 100, gain: 0, q: 0.7),
        ParametricBand(kind: .bell, frequency: 1000, gain: 0, q: 1),
        ParametricBand(kind: .highShelf, frequency: 8000, gain: 0, q: 0.7),
    ]

    /// Spreads 10-band gains across the 32 bands (linear in log-frequency).
    static func interpolate(_ g10: [Float]) -> [Float] {
        let x10 = frequencies10.map { log2($0) }
        return frequencies32.map { f in
            let x = log2(f)
            if x <= x10[0] { return g10[0] }
            if x >= x10[x10.count - 1] { return g10[g10.count - 1] }
            let i = x10.lastIndex(where: { $0 <= x }) ?? 0
            let t = (x - x10[i]) / (x10[i + 1] - x10[i])
            return g10[i] + (g10[i + 1] - g10[i]) * t
        }
    }
}
