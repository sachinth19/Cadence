import SwiftUI

/// The equalizer window. A rack-mount unit in the Retro theme, a clean panel otherwise.
struct EqualizerView: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        EqualizerPanel().themed(ui.theme)
    }
}

private struct EqualizerPanel: View {
    @Environment(Equalizer.self) private var eq
    @Environment(\.palette) private var pal

    private let faderHeight: CGFloat = 170

    private var presetBinding: Binding<String> {
        Binding(
            get: { eq.presetName },
            set: { name in
                if let preset = EQPreset.all.first(where: { $0.name == name }) { eq.apply(preset) }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if pal.isRetro { retroHeader } else { plainHeader }

            HStack(alignment: .top, spacing: 2) {
                VStack(alignment: .trailing) {
                    Text("+12")
                    Spacer()
                    Text("0")
                    Spacer()
                    Text("−12")
                }
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(faderLabelColor)
                .frame(height: faderHeight)
                .padding(.top, 20)
                .padding(.trailing, 6)

                BandSlider(
                    label: pal.isRetro ? "PRE" : "Pre",
                    value: Binding(get: { eq.preamp }, set: { eq.setPreamp($0) }),
                    height: faderHeight
                )

                Rectangle()
                    .fill(faderLabelColor.opacity(0.3))
                    .frame(width: 1, height: faderHeight + 40)
                    .padding(.horizontal, 8)

                ForEach(Equalizer.frequencies.indices, id: \.self) { i in
                    BandSlider(
                        label: Equalizer.label(for: Equalizer.frequencies[i]),
                        value: Binding(get: { eq.gains[i] }, set: { eq.setGain($0, band: i) }),
                        height: faderHeight
                    )
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 8).fill(panelFill))
            .overlay {
                if pal.isRetro {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(LinearGradient(colors: [.black.opacity(0.4), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .padding(-1)
                }
            }
            .disabled(!eq.isEnabled)
            .opacity(eq.isEnabled ? 1 : 0.5)

            if pal.isRetro {
                HStack {
                    Text("DRAG A FADER TO BOOST OR CUT. IF LOUD SONGS DISTORT, LOWER PRE.").engraved()
                    Spacer()
                    Text("10-BAND  ·  32 HZ – 16 KHZ").engraved()
                }
            } else {
                Text("Drag a slider to boost or cut a frequency. If loud songs distort, lower Pre.")
                    .font(.caption)
                    .foregroundStyle(pal.secondaryText)
            }
        }
        .padding(20)
        .frame(width: 700)
        .background {
            if pal.isRetro { BrushedMetal() } else if let bg = pal.background { bg } else { Color.clear }
        }
    }

    private var faderLabelColor: Color { pal.isRetro ? Retro.cream.opacity(0.6) : pal.secondaryText }

    private var panelFill: Color { pal.eqPanel }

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
                ForEach(EQPreset.all) { preset in
                    Button(preset.name) { eq.apply(preset) }
                }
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
            Picker("Preset", selection: presetBinding) {
                ForEach(EQPreset.all) { preset in
                    Text(preset.name).tag(preset.name)
                }
                if eq.presetName == Equalizer.customName {
                    Divider()
                    Text(Equalizer.customName).tag(Equalizer.customName)
                }
            }
            .frame(width: 230)
            Button("Reset") { eq.reset() }
                .buttonStyle(AdaptiveKeyStyle())
        }
    }
}

struct BandSlider: View {
    let label: String
    @Binding var value: Float
    var height: CGFloat = 170
    @Environment(\.palette) private var pal

    var body: some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.1f", value))
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .glow(pal.isRetro ? Retro.amber : pal.secondaryText, radius: pal.isRetro ? 2 : 0)
                .frame(height: 14)
            VerticalSlider(value: $value, range: Equalizer.gainRange)
                .frame(width: 32, height: height)
            Text(label)
                .font(.system(size: 9, weight: .heavy, design: pal.isRetro ? .monospaced : .default))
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
            let span = range.upperBound - range.lowerBound
            let y = h * (1 - CGFloat((value - range.lowerBound) / span))
            let zeroY = h * (1 - CGFloat((0 - range.lowerBound) / span))
            let tickColor = pal.isRetro ? Retro.cream : pal.secondaryText

            ZStack(alignment: .top) {
                ForEach(0..<9, id: \.self) { i in
                    Rectangle()
                        .fill(tickColor.opacity(i == 4 ? 0.5 : 0.18))
                        .frame(width: i == 4 ? 26 : 18, height: 1)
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
                        .frame(width: 28, height: 14)
                        .overlay(Rectangle().fill(.black.opacity(0.7)).frame(height: 1.5))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.5), lineWidth: 1))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
                        .offset(y: y - 7)
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .offset(y: y - 8)
                }
            }
            .frame(width: geo.size.width, height: h, alignment: .top)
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
