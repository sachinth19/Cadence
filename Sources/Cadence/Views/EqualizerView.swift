import SwiftUI

/// The equalizer window. A rack-mount unit in the Retro theme, a clean panel otherwise.
struct EqualizerView: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        EqualizerPanel().themed(ui.theme, accent: ui.accentChoice.color)
    }
}

private struct EqualizerPanel: View {
    @Environment(Equalizer.self) private var eq
    @Environment(\.palette) private var pal

    @State private var savingPreset = false
    @State private var newPresetName = ""

    private let faderHeight: CGFloat = 170

    private var labelColor: Color { pal.isRetro ? Retro.cream.opacity(0.7) : pal.secondaryText }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if pal.isRetro { retroHeader } else { plainHeader }

            HStack {
                Picker("Mode", selection: Binding(get: { eq.mode }, set: { eq.setMode($0) })) {
                    ForEach(EQMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                Spacer()
                if eq.mode != .parametric {
                    ResponseCurve(bands: eq.activeBands)
                        .frame(width: 240, height: 36)
                        .opacity(eq.isEnabled ? 1 : 0.5)
                }
            }

            Group {
                if eq.mode == .parametric { parametricPanel } else { graphicPanel }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(pal.eqPanel))
            .overlay {
                if pal.isRetro {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(LinearGradient(colors: [.black.opacity(0.4), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .padding(-1)
                }
            }
            .disabled(!eq.isEnabled)
            .opacity(eq.isEnabled ? 1 : 0.5)

            HStack(spacing: 10) {
                shelf("Bass", value: eq.bassBoost) { eq.setBassBoost($0) }
                shelf("Treble", value: eq.treble) { eq.setTreble($0) }
                Spacer()
                Toggle(isOn: Binding(get: { eq.autoPreamp }, set: { eq.setAutoPreamp($0) })) {
                    footerLabel("Auto Preamp")
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help("Lowers the preamp by exactly as much as you boost, so loud songs don't distort")
            }
            footerLabel(eq.mode == .parametric
                ? "Drag the sliders to shape each band. Import AutoEq from the Preset menu to correct your headphones."
                : (eq.autoPreamp ? "Drag a slider to boost or cut. Pre follows your boosts automatically." : "Drag a slider to boost or cut. If loud songs distort, lower Pre or turn on Auto Preamp."))
        }
        .alert("Save Preset", isPresented: $savingPreset) {
            TextField("Name", text: $newPresetName)
            Button("Save") { eq.saveCurrent(as: newPresetName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current bands, preamp, bass and treble.")
        }
        .padding(20)
        .frame(width: eq.mode == .graphic32 ? 920 : 720)
        .background {
            if pal.isRetro { BrushedMetal() } else if let bg = pal.background { bg } else { Color.clear }
        }
    }

    private func shelf(_ title: String, value: Float, set: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 6) {
            footerLabel(title)
            Slider(value: Binding(get: { Double(value) }, set: { set(Float($0)) }), in: 0...12)
                .frame(width: 140)
                .disabled(!eq.isEnabled)
            Text(String(format: "+%.1f dB", value))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(pal.isRetro ? Color.black.opacity(0.7) : pal.secondaryText)
                .frame(width: 56, alignment: .leading)
        }
    }

    /// Built-in presets, your saved ones, and saving / importing.
    @ViewBuilder
    private var presetMenuItems: some View {
        Section("Built In") {
            ForEach(EQPreset.all) { preset in
                Button(preset.name) { eq.apply(preset) }
            }
        }
        if !eq.userPresets.isEmpty {
            Section("Saved") {
                ForEach(eq.userPresets) { preset in
                    Button(preset.name) { eq.apply(preset) }
                }
            }
        }
        Divider()
        Button("Save Current as Preset…") {
            newPresetName = eq.presetName == Equalizer.customName ? "" : eq.presetName
            savingPreset = true
        }
        Button("Import AutoEq Headphone File…") { eq.presentAutoEqImport() }
        if !eq.userPresets.isEmpty {
            Menu("Delete Saved Preset") {
                ForEach(eq.userPresets) { preset in
                    Button(preset.name) { eq.deleteUserPreset(preset.id) }
                }
            }
        }
    }

    @ViewBuilder
    private func footerLabel(_ text: String) -> some View {
        if pal.isRetro {
            Text(text.uppercased()).engraved()
        } else {
            Text(text).font(.caption).foregroundStyle(pal.secondaryText)
        }
    }

    // MARK: Graphic

    private var graphicPanel: some View {
        let compact = eq.mode == .graphic32
        return HStack(alignment: .top, spacing: compact ? 1 : 2) {
            VStack(alignment: .trailing) {
                Text("+12")
                Spacer()
                Text("0")
                Spacer()
                Text("−12")
            }
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(labelColor)
            .frame(height: faderHeight)
            .padding(.top, 20)
            .padding(.trailing, 6)

            BandSlider(
                label: pal.isRetro ? "PRE" : "Pre",
                value: Binding(get: { eq.preamp }, set: { eq.setPreamp($0) }),
                height: faderHeight
            )
            .frame(width: 40)

            Rectangle()
                .fill(labelColor.opacity(0.3))
                .frame(width: 1, height: faderHeight + 40)
                .padding(.horizontal, 6)

            ForEach(eq.frequencies.indices, id: \.self) { i in
                BandSlider(
                    label: Equalizer.label(for: eq.frequencies[i]),
                    value: Binding(get: { eq.gains[i] }, set: { eq.setGain($0, band: i) }),
                    height: faderHeight,
                    compact: compact
                )
            }
        }
    }

    // MARK: Parametric

    private var parametricPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            ResponseCurve(bands: eq.activeBands)
                .frame(height: 130)

            ForEach(eq.parametric) { band in
                ParametricRow(band: band)
            }

            HStack {
                if eq.parametric.count < Equalizer.maxParametricBands {
                    Button { eq.addBand() } label: {
                        Label(pal.isRetro ? "ADD BAND" : "Add Band", systemImage: "plus")
                    }
                    .buttonStyle(AdaptiveKeyStyle())
                }
                Spacer()
                Text("\(eq.parametric.count) of \(Equalizer.maxParametricBands) bands")
                    .font(.caption)
                    .foregroundStyle(labelColor)
            }
        }
    }

    // MARK: Headers

    private var retroHeader: some View {
        HStack(spacing: 12) {
            Text("GRAPHIC EQUALIZER").engraved(.system(size: 13, weight: .black).width(.expanded))
            Spacer()
            LEDButton(title: eq.isEnabled ? "ON" : "OFF", isOn: eq.isEnabled) { eq.setEnabled(!eq.isEnabled) }
            LCDGlass {
                Text(eq.presetName.uppercased())
                    .font(Retro.lcd(12))
                    .glow(Retro.lcdGreen, radius: 2)
                    .lineLimit(1)
            }
            .frame(width: 170, height: 32)
            Menu {
                presetMenuItems
            } label: {
                Text("PRESET")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button("RESET") { eq.reset() }
                .buttonStyle(RetroKeyStyle())
        }
    }

    private var plainHeader: some View {
        HStack(spacing: 12) {
            Text(pal.isTerminal ? "> equalizer" : "Equalizer").headingStyle(pal)
            Toggle("On", isOn: Binding(get: { eq.isEnabled }, set: { eq.setEnabled($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
            Spacer()
            Menu {
                presetMenuItems
            } label: {
                Text("Preset: \(eq.presetName)")
            }
            .fixedSize()
            Button("Reset") { eq.reset() }
                .buttonStyle(AdaptiveKeyStyle())
        }
    }
}

// MARK: - Graphic band

struct BandSlider: View {
    let label: String
    @Binding var value: Float
    var height: CGFloat = 170
    var compact = false
    @Environment(\.palette) private var pal

    var body: some View {
        VStack(spacing: 6) {
            Text(String(format: compact ? "%+.0f" : "%+.1f", value))
                .font(.system(size: compact ? 8 : 9, weight: .semibold, design: .monospaced))
                .glow(pal.isRetro ? Retro.amber : pal.secondaryText, radius: pal.isRetro ? 2 : 0)
                .frame(height: 14)
            VerticalSlider(value: $value, range: Equalizer.gainRange)
                .frame(width: compact ? 18 : 32, height: height)
            Text(label)
                .font(.system(size: compact ? 7 : 9, weight: .heavy, design: pal.isRetro ? .monospaced : .default))
                .foregroundStyle(pal.isRetro ? Retro.cream.opacity(0.75) : pal.secondaryText)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}

/// A vertical fader centred on 0 dB, moving in 0.5 dB steps.
struct VerticalSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    @Environment(\.palette) private var pal

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let span = range.upperBound - range.lowerBound
            let y = h * (1 - CGFloat((value - range.lowerBound) / span))
            let zeroY = h * (1 - CGFloat((0 - range.lowerBound) / span))
            let tickColor = pal.isRetro ? Retro.cream : pal.secondaryText
            let capWidth = min(28, w - 2)

            ZStack(alignment: .top) {
                ForEach(0..<9, id: \.self) { i in
                    Rectangle()
                        .fill(tickColor.opacity(i == 4 ? 0.5 : 0.18))
                        .frame(width: i == 4 ? min(26, w) : min(18, w * 0.7), height: 1)
                        .offset(y: h * CGFloat(i) / 8)
                }
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(pal.isRetro ? Color.black : tickColor.opacity(0.25))
                    .frame(width: 5, height: h)
                Rectangle()
                    .fill(pal.accent)
                    .frame(width: 3, height: abs(zeroY - y))
                    .shadow(color: pal.isRetro ? Retro.amber : .clear, radius: 3)
                    .offset(y: min(y, zeroY))
                if pal.isRetro {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.6), Color(white: 0.85)], startPoint: .top, endPoint: .bottom))
                        .frame(width: capWidth, height: 14)
                        .overlay(Rectangle().fill(.black.opacity(0.7)).frame(height: 1.5))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.5), lineWidth: 1))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
                        .offset(y: y - 7)
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: min(16, w), height: min(16, w))
                        .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .offset(y: y - min(16, w) / 2)
                }
            }
            .frame(width: w, height: h, alignment: .top)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let fraction = 1 - min(max(g.location.y / h, 0), 1)
                        let raw = range.lowerBound + Float(fraction) * span
                        value = (raw * 2).rounded() / 2
                    }
            )
        }
    }
}

// MARK: - Parametric band row

private struct ParametricRow: View {
    let band: ParametricBand
    @Environment(Equalizer.self) private var eq
    @Environment(\.palette) private var pal

    private var labelColor: Color { pal.isRetro ? Retro.cream.opacity(0.75) : pal.secondaryText }

    private func update(_ change: (inout ParametricBand) -> Void) {
        var b = band
        change(&b)
        eq.updateBand(b)
    }

    var body: some View {
        HStack(spacing: 14) {
            Picker("Type", selection: Binding(get: { band.kind }, set: { k in update { $0.kind = k } })) {
                ForEach(FilterKind.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 110)

            control("Freq", value: frequencyText) {
                Slider(
                    value: Binding(
                        get: { Double(log2(band.frequency)) },
                        set: { v in update { $0.frequency = Float(pow(2, v)).rounded() } }
                    ),
                    in: Double(log2(Equalizer.frequencyRange.lowerBound))...Double(log2(Equalizer.frequencyRange.upperBound))
                )
            }

            control("Gain", value: band.kind.usesGain ? String(format: "%+.1f dB", band.gain) : "—") {
                Slider(
                    value: Binding(
                        get: { Double(band.gain) },
                        set: { v in update { $0.gain = (Float(v) * 2).rounded() / 2 } }
                    ),
                    in: Double(Equalizer.gainRange.lowerBound)...Double(Equalizer.gainRange.upperBound)
                )
                .disabled(!band.kind.usesGain)
            }

            control("Q", value: String(format: "%.2f", band.q)) {
                Slider(
                    value: Binding(
                        get: { Double(log2(band.q)) },
                        set: { v in update { $0.q = Float(pow(2, v)) } }
                    ),
                    in: Double(log2(Equalizer.qRange.lowerBound))...Double(log2(Equalizer.qRange.upperBound))
                )
            }

            Button { eq.removeBand(band.id) } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(labelColor)
            }
            .buttonStyle(.plain)
            .help("Remove band")
        }
    }

    private var frequencyText: String {
        band.frequency >= 1000 ? String(format: "%.2f kHz", band.frequency / 1000) : String(format: "%.0f Hz", band.frequency)
    }

    private func control<C: View>(_ title: String, value: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption2.weight(.semibold)).foregroundStyle(labelColor)
                Spacer()
                Text(value).font(.system(size: 10, design: .monospaced)).foregroundStyle(pal.isRetro ? Retro.cream : pal.text)
            }
            content().controlSize(.small)
        }
        .frame(minWidth: 130)
    }
}

// MARK: - Response curve

/// The combined frequency response of every active band (approximated with RBJ biquads).
private struct ResponseCurve: View {
    let bands: [ParametricBand]
    @Environment(\.palette) private var pal

    var body: some View {
        let accent = pal.accent
        let grid = pal.isRetro ? Retro.cream : pal.secondaryText
        Canvas { gc, size in
            let fMin = 20.0, fMax = 20000.0, dbRange = 15.0
            let compact = size.height < 60
            func x(_ f: Double) -> CGFloat { CGFloat(log10(f / fMin) / log10(fMax / fMin)) * size.width }
            func y(_ db: Double) -> CGFloat { size.height / 2 - CGFloat(db / dbRange) * size.height / 2 }

            if !compact {
                for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                    gc.fill(Path(CGRect(x: x(f), y: 0, width: 0.5, height: size.height)), with: .color(grid.opacity(0.15)))
                }
                for db in [-12.0, -6, 6, 12] {
                    gc.fill(Path(CGRect(x: 0, y: y(db), width: size.width, height: 0.5)), with: .color(grid.opacity(0.12)))
                }
                for (f, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
                    gc.draw(Text(label).font(.system(size: 8)).foregroundStyle(grid.opacity(0.6)), at: CGPoint(x: x(f) + 10, y: size.height - 7))
                }
            }
            gc.fill(Path(CGRect(x: 0, y: y(0), width: size.width, height: 1)), with: .color(grid.opacity(0.35)))

            var curve = Path()
            var fill = Path()
            let steps = compact ? 90 : 180
            for i in 0...steps {
                let f = fMin * pow(fMax / fMin, Double(i) / Double(steps))
                var db = 0.0
                for band in bands { db += Equalizer.response(band, at: f) }
                let point = CGPoint(x: x(f), y: y(min(max(db, -dbRange), dbRange)))
                if i == 0 {
                    curve.move(to: point)
                    fill.move(to: CGPoint(x: point.x, y: y(0)))
                }
                curve.addLine(to: point)
                fill.addLine(to: point)
            }
            fill.addLine(to: CGPoint(x: size.width, y: y(0)))
            fill.closeSubpath()
            gc.fill(fill, with: .color(accent.opacity(0.15)))
            gc.stroke(curve, with: .color(accent), lineWidth: compact ? 1.5 : 2)
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(pal.theme == .normal ? 0.04 : 0.3)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
