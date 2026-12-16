import AVFoundation
import AppKit
import Observation
import UniformTypeIdentifiers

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

/// An equalizer setting the user saved (or imported from AutoEq).
struct UserEQPreset: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var mode: String
    var gains10: [Float]
    var gains32: [Float]
    var parametric: [ParametricBand]
    var preamp: Float
    var bassBoost: Float
    var treble: Float
}

/// Graphic (10 or 32 band) and parametric equalizer backed by one AVAudioUnitEQ,
/// plus a bass-boost shelf. Settings persist in UserDefaults.
///
/// Band layout in the AVAudioUnitEQ: 0..<32 graphic, 32..<42 parametric, 42 bass boost, 43 treble.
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
    static let maxParametricBands = 10
    static let customName = "Custom"

    private static let graphicSlots = 0..<32
    private static let parametricSlots = 32..<42
    private static let bassSlot = 42
    private static let trebleSlot = 43

    let node = AVAudioUnitEQ(numberOfBands: 44)

    private(set) var mode: EQMode
    private(set) var gains10: [Float]
    private(set) var gains32: [Float]
    private(set) var parametric: [ParametricBand]
    private(set) var preamp: Float
    private(set) var bassBoost: Float
    private(set) var treble: Float
    private(set) var isEnabled: Bool
    private(set) var presetName: String
    /// Sets the preamp automatically so boosts can't clip.
    private(set) var autoPreamp: Bool
    private(set) var userPresets: [UserEQPreset]
    /// Set by bit-perfect playback: the EQ is skipped without changing the user's on/off choice.
    @ObservationIgnored private var forcedBypass = false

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
        treble = Float(d.double(forKey: "eq.treble"))
        autoPreamp = d.bool(forKey: "eq.autoPreamp")
        if let data = d.data(forKey: "eq.userPresets"),
           let saved = try? JSONDecoder().decode([UserEQPreset].self, from: data) {
            userPresets = saved
        } else {
            userPresets = []
        }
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
        if mode == .parametric { mode = .graphic10 }
        gains10 = preset.gains
        gains32 = Self.interpolate(preset.gains)
        preamp = preset.suggestedPreamp
        presetName = preset.name
        applyToNode()
        save()
    }

    // MARK: Saved presets

    func apply(_ preset: UserEQPreset) {
        mode = EQMode(rawValue: preset.mode) ?? mode
        if preset.gains10.count == 10 { gains10 = preset.gains10.map(clamp) }
        if preset.gains32.count == 32 { gains32 = preset.gains32.map(clamp) }
        parametric = Array(preset.parametric.prefix(Self.maxParametricBands))
        preamp = clamp(preset.preamp)
        bassBoost = min(max(preset.bassBoost, 0), 12)
        treble = min(max(preset.treble, 0), 12)
        presetName = preset.name
        applyToNode()
        save()
    }

    /// Saves the current setting under `name`, replacing a saved preset with the same name.
    func saveCurrent(as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = UserEQPreset(
            name: trimmed, mode: mode.rawValue, gains10: gains10, gains32: gains32,
            parametric: parametric, preamp: preamp, bassBoost: bassBoost, treble: treble
        )
        if let i = userPresets.firstIndex(where: { $0.name == trimmed }) {
            userPresets[i] = UserEQPreset(
                id: userPresets[i].id, name: trimmed, mode: preset.mode, gains10: preset.gains10, gains32: preset.gains32,
                parametric: preset.parametric, preamp: preset.preamp, bassBoost: preset.bassBoost, treble: preset.treble
            )
        } else {
            userPresets.append(preset)
        }
        presetName = trimmed
        save()
    }

    func deleteUserPreset(_ id: UUID) {
        userPresets.removeAll { $0.id == id }
        save()
    }

    // MARK: AutoEq

    /// Imports a headphone correction from AutoEq: a "ParametricEQ.txt" or "GraphicEQ.txt" file.
    func presentAutoEqImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Choose an AutoEq ParametricEQ.txt or GraphicEQ.txt file for your headphones"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let result = AutoEqFile.parse(text) else {
            let alert = NSAlert()
            alert.messageText = "This isn't an AutoEq file"
            alert.informativeText = "Cadence can import the ParametricEQ.txt and GraphicEQ.txt files from autoeq.app or the AutoEq project."
            alert.runModal()
            return
        }
        var name = url.deletingPathExtension().lastPathComponent
        for suffix in [" ParametricEQ", " GraphicEQ", " FixedBandEQ"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        if let bands = result.parametric {
            mode = .parametric
            parametric = Array(bands.prefix(Self.maxParametricBands))
        } else if let g32 = result.graphic32 {
            mode = .graphic32
            gains32 = g32.map(clamp)
        }
        preamp = clamp(result.preamp)
        bassBoost = 0
        treble = 0
        autoPreamp = false
        isEnabled = true
        applyToNode()
        saveCurrent(as: name)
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
        setTreble(0)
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
        autoPreamp = false
        preamp = clamp(value)
        node.globalGain = preamp
        save()
    }

    func setAutoPreamp(_ on: Bool) {
        autoPreamp = on
        applyToNode()
        save()
    }

    func setBassBoost(_ value: Float) {
        bassBoost = min(max(value, 0), 12)
        applyToNode()
        save()
    }

    func setTreble(_ value: Float) {
        treble = min(max(value, 0), 12)
        applyToNode()
        save()
    }

    /// Every active filter as parametric bands, for drawing the curve and for auto preamp.
    var activeBands: [ParametricBand] {
        var out: [ParametricBand] = []
        switch mode {
        case .graphic10:
            let q = Self.q(forBandwidth: 1)
            for (f, g) in zip(Self.frequencies10, gains10) where g != 0 {
                out.append(ParametricBand(kind: .bell, frequency: f, gain: g, q: q))
            }
        case .graphic32:
            let q = Self.q(forBandwidth: 1.0 / 3.0)
            for (f, g) in zip(Self.frequencies32, gains32) where g != 0 {
                out.append(ParametricBand(kind: .bell, frequency: f, gain: g, q: q))
            }
        case .parametric:
            out = parametric
        }
        if bassBoost > 0 { out.append(ParametricBand(kind: .lowShelf, frequency: 90, gain: bassBoost, q: 0.7)) }
        if treble > 0 { out.append(ParametricBand(kind: .highShelf, frequency: 8000, gain: treble, q: 0.7)) }
        return out
    }

    /// The highest point of the combined curve, in dB.
    nonisolated static func peakGain(of bands: [ParametricBand]) -> Float {
        guard !bands.isEmpty else { return 0 }
        var peak = -Double.infinity
        for i in 0...160 {
            let f = 20 * pow(1000.0, Double(i) / 160)
            var db = 0.0
            for band in bands { db += response(band, at: f) }
            peak = max(peak, db)
        }
        return Float(peak)
    }

    nonisolated static func q(forBandwidth octaves: Float) -> Float {
        1 / (2 * sinh(log(2) / 2 * octaves))
    }

    /// Magnitude in dB of one band at frequency `f` (RBJ biquad at a 48 kHz reference).
    nonisolated static func response(_ band: ParametricBand, at f: Double) -> Double {
        let fs = 48000.0
        let f0 = min(Double(band.frequency), fs / 2 * 0.99)
        let w0 = 2 * Double.pi * f0 / fs
        let cosw = cos(w0)
        let alpha = sin(w0) / (2 * Double(band.q))
        let a = pow(10, Double(band.gain) / 40)
        let sq = 2 * sqrt(a) * alpha

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch band.kind {
        case .bell:
            b0 = 1 + alpha * a; b1 = -2 * cosw; b2 = 1 - alpha * a
            a0 = 1 + alpha / a; a1 = -2 * cosw; a2 = 1 - alpha / a
        case .lowShelf:
            b0 = a * ((a + 1) - (a - 1) * cosw + sq)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
            b2 = a * ((a + 1) - (a - 1) * cosw - sq)
            a0 = (a + 1) + (a - 1) * cosw + sq
            a1 = -2 * ((a - 1) + (a + 1) * cosw)
            a2 = (a + 1) + (a - 1) * cosw - sq
        case .highShelf:
            b0 = a * ((a + 1) + (a - 1) * cosw + sq)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
            b2 = a * ((a + 1) + (a - 1) * cosw - sq)
            a0 = (a + 1) - (a - 1) * cosw + sq
            a1 = 2 * ((a - 1) - (a + 1) * cosw)
            a2 = (a + 1) - (a - 1) * cosw - sq
        case .lowPass:
            b0 = (1 - cosw) / 2; b1 = 1 - cosw; b2 = (1 - cosw) / 2
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        case .highPass:
            b0 = (1 + cosw) / 2; b1 = -(1 + cosw); b2 = (1 + cosw) / 2
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        case .notch:
            b0 = 1; b1 = -2 * cosw; b2 = 1
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        }

        let w = 2 * Double.pi * f / fs
        let numRe = b0 + b1 * cos(w) + b2 * cos(2 * w)
        let numIm = -(b1 * sin(w) + b2 * sin(2 * w))
        let denRe = a0 + a1 * cos(w) + a2 * cos(2 * w)
        let denIm = -(a1 * sin(w) + a2 * sin(2 * w))
        let mag2 = (numRe * numRe + numIm * numIm) / max(denRe * denRe + denIm * denIm, 1e-12)
        return 10 * log10(max(mag2, 1e-12))
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        node.bypass = !on || forcedBypass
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

        let high = bands[Self.trebleSlot]
        high.filterType = .highShelf
        high.frequency = 8000
        high.gain = treble
        high.bypass = treble <= 0

        if autoPreamp {
            preamp = min(0, max(Self.gainRange.lowerBound, -Self.peakGain(of: activeBands)))
            preamp = (preamp * 10).rounded() / 10
        }
        node.globalGain = preamp
        node.bypass = !isEnabled || forcedBypass
    }

    func setForcedBypass(_ on: Bool) {
        forcedBypass = on
        node.bypass = !isEnabled || on
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "eq.mode")
        d.set(gains10.map(Double.init), forKey: "eq.gains")
        d.set(gains32.map(Double.init), forKey: "eq.gains32")
        if let data = try? JSONEncoder().encode(parametric) { d.set(data, forKey: "eq.parametric") }
        d.set(Double(preamp), forKey: "eq.preamp")
        d.set(Double(bassBoost), forKey: "eq.bass")
        d.set(Double(treble), forKey: "eq.treble")
        d.set(autoPreamp, forKey: "eq.autoPreamp")
        if let data = try? JSONEncoder().encode(userPresets) { d.set(data, forKey: "eq.userPresets") }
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

/// Reads AutoEq's headphone correction files.
@MainActor
enum AutoEqFile {
    struct Result {
        var preamp: Float
        var parametric: [ParametricBand]?
        var graphic32: [Float]?
    }

    static func parse(_ text: String) -> Result? {
        var preamp: Float = 0
        var bands: [ParametricBand] = []
        var graphic: [(Float, Float)] = []

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if lower.hasPrefix("preamp:") {
                preamp = number(after: "preamp:", in: lower) ?? 0
            } else if lower.hasPrefix("graphiceq:") {
                let body = line.dropFirst("GraphicEQ:".count)
                for pair in body.split(separator: ";") {
                    let parts = pair.split(whereSeparator: { $0 == " " || $0 == "\t" })
                    if parts.count >= 2, let f = Float(parts[0]), let g = Float(parts[1]) { graphic.append((f, g)) }
                }
            } else if lower.hasPrefix("filter") {
                let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                guard let onIndex = tokens.firstIndex(where: { $0.uppercased() == "ON" }), onIndex + 1 < tokens.count else { continue }
                let kind: FilterKind
                switch tokens[onIndex + 1].uppercased() {
                case "PK", "PEQ", "MODAL": kind = .bell
                case "LS", "LSC", "LSQ", "LS 6DB", "LS 12DB": kind = .lowShelf
                case "HS", "HSC", "HSQ": kind = .highShelf
                case "LP", "LPQ": kind = .lowPass
                case "HP", "HPQ": kind = .highPass
                case "NO": kind = .notch
                default: continue
                }
                func value(_ key: String) -> Float? {
                    guard let i = tokens.firstIndex(where: { $0.lowercased() == key }), i + 1 < tokens.count else { return nil }
                    return Float(tokens[i + 1])
                }
                guard let fc = value("fc") else { continue }
                bands.append(ParametricBand(
                    kind: kind,
                    frequency: min(max(fc, 20), 20000),
                    gain: min(max(value("gain") ?? 0, -12), 12),
                    q: min(max(value("q") ?? 0.71, 0.1), 10)
                ))
            }
        }

        if !bands.isEmpty { return Result(preamp: preamp, parametric: bands) }
        guard graphic.count >= 2 else { return nil }
        let sorted = graphic.sorted { $0.0 < $1.0 }
        let gains = Equalizer.frequencies32.map { f -> Float in
            let x = log2(f)
            if x <= log2(sorted[0].0) { return sorted[0].1 }
            if x >= log2(sorted[sorted.count - 1].0) { return sorted[sorted.count - 1].1 }
            let i = sorted.lastIndex(where: { log2($0.0) <= x }) ?? 0
            let x0 = log2(sorted[i].0), x1 = log2(sorted[i + 1].0)
            let t = x1 > x0 ? (x - x0) / (x1 - x0) : 0
            return sorted[i].1 + (sorted[i + 1].1 - sorted[i].1) * t
        }
        let peak = gains.max() ?? 0
        return Result(preamp: graphic.isEmpty ? 0 : min(preamp, -max(0, peak)), graphic32: gains)
    }

    private static func number(after prefix: String, in text: String) -> Float? {
        let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        let num = rest.prefix { $0.isNumber || $0 == "-" || $0 == "." || $0 == "+" }
        return Float(num)
    }
}
