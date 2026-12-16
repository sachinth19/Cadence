import SwiftUI

// MARK: - Theme

enum Retro {
    static let amber = Color(red: 1.0, green: 0.70, blue: 0.18)
    static let lcdGreen = Color(red: 0.55, green: 1.0, blue: 0.62)
    static let red = Color(red: 0.85, green: 0.12, blue: 0.06)
    static let cream = Color(red: 0.96, green: 0.92, blue: 0.80)
    static let screen = Color(red: 0.075, green: 0.068, blue: 0.062)
    static let sidebar = Color(red: 0.105, green: 0.088, blue: 0.072)
    static let walnutDark = Color(red: 0.20, green: 0.11, blue: 0.055)
    static let walnutLight = Color(red: 0.42, green: 0.25, blue: 0.13)
    static let ink = Color(red: 0.12, green: 0.15, blue: 0.45)

    static func lcd(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.condensed) }
    static func handwriting(_ size: CGFloat) -> Font { .custom("Marker Felt", size: size) }
    static let engravedFont: Font = .system(size: 8.5, weight: .heavy).width(.expanded)
    static let list: Font = .system(size: 12, design: .monospaced)
}

extension View {
    /// Glowing LCD / LED text.
    func glow(_ color: Color, radius: CGFloat = 3) -> some View {
        foregroundStyle(color).shadow(color: color.opacity(0.75), radius: radius)
    }

    /// Text stamped into a metal faceplate.
    func engraved(_ font: Font = Retro.engravedFont) -> some View {
        self.font(font)
            .foregroundStyle(Color.black.opacity(0.62))
            .shadow(color: .white.opacity(0.55), radius: 0, y: 0.6)
    }
}

// MARK: - Materials

struct BrushedMetal: View {
    var body: some View {
        Canvas { gc, size in
            gc.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [Color(white: 0.86), Color(white: 0.72), Color(white: 0.80)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            var y: CGFloat = 0
            while y < size.height {
                let noise = abs(sin(Double(y) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
                let color: Color = Int(y) % 2 == 0 ? .white : .black
                gc.fill(
                    Path(CGRect(x: 0, y: y, width: size.width, height: 0.6)),
                    with: .color(color.opacity(0.025 + 0.06 * noise))
                )
                y += 1
            }
        }
    }
}

struct WalnutPanel: View {
    var body: some View {
        Canvas { gc, size in
            gc.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [Retro.walnutDark, Retro.walnutLight, Retro.walnutDark]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
                )
            )
            var x: CGFloat = 1.5
            var i = 0
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: 0))
                var y: CGFloat = 0
                while y <= size.height {
                    let dx = sin(y / 23 + CGFloat(i) * 1.7) * 1.4 + sin(y / 7 + CGFloat(i)) * 0.4
                    p.addLine(to: CGPoint(x: x + dx, y: y))
                    y += 4
                }
                gc.stroke(
                    p,
                    with: .color(.black.opacity(i % 3 == 0 ? 0.35 : 0.16)),
                    lineWidth: i % 4 == 0 ? 1.2 : 0.6
                )
                x += 2.6
                i += 1
            }
        }
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.12)).frame(width: 1) }
        .overlay(alignment: .trailing) { Rectangle().fill(.black.opacity(0.5)).frame(width: 1) }
    }
}

struct Scanlines: View {
    var body: some View {
        Canvas { gc, size in
            var y: CGFloat = 0
            while y < size.height {
                gc.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black))
                y += 2.5
            }
        }
        .allowsHitTesting(false)
    }
}

/// Dark green LCD glass with scanlines, reflection and a bevelled bezel.
struct LCDGlass<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.04, green: 0.11, blue: 0.07), Color(red: 0.015, green: 0.045, blue: 0.03)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .overlay(Scanlines().opacity(0.22))
            .overlay(
                LinearGradient(colors: [.white.opacity(0.08), .clear], startPoint: .top, endPoint: .center)
                    .allowsHitTesting(false)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.black.opacity(0.85), lineWidth: 2))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [.black.opacity(0.35), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
                    .padding(-2)
            )
    }
}

// MARK: - LCD pieces

/// Time readout with faint "ghost" segments behind it, like a real LCD.
struct LCDTime: View {
    let seconds: Double
    var size: CGFloat = 32

    var body: some View {
        let text = formatTime(seconds)
        let ghost = String(text.map { $0 == ":" ? ":" : "8" })
        ZStack(alignment: .leading) {
            Text(ghost).foregroundStyle(Retro.lcdGreen.opacity(0.07))
            Text(text).glow(Retro.lcdGreen, radius: 4)
        }
        .font(Retro.lcd(size))
    }
}

private struct WidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Scrolls text that doesn't fit, like a 90s player's title display.
struct Marquee: View {
    let text: String
    var font: Font = Retro.lcd(13)
    var color: Color = Retro.lcdGreen
    @State private var textWidth: CGFloat = 0
    @Environment(\.visualsActive) private var visualsActive

    private var label: some View {
        Text(text).font(font).glow(color, radius: 2.5).lineLimit(1).fixedSize()
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            if textWidth <= w {
                label.frame(width: w, alignment: .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !visualsActive)) { tl in
                    let gap: CGFloat = 48
                    let cycle = Double(textWidth + gap)
                    let offset = (tl.date.timeIntervalSinceReferenceDate * 28).truncatingRemainder(dividingBy: cycle)
                    HStack(spacing: gap) { label; label }
                        .offset(x: -CGFloat(offset))
                        .frame(width: w, alignment: .leading)
                }
            }
        }
        .clipped()
        .background(
            label.hidden().background(
                GeometryReader { Color.clear.preference(key: WidthKey.self, value: $0.size.width) }
            )
        )
        .onPreferenceChange(WidthKey.self) { textWidth = $0 }
    }
}

/// Segmented LED spectrum analyzer.
struct SpectrumView: View {
    let analyzer: Analyzer
    var segments = 9
    @Environment(\.visualsActive) private var visualsActive

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !visualsActive)) { tl in
            let bands = analyzer.readBands()
            Canvas { gc, size in
                _ = tl.date
                let n = bands.count
                let gap: CGFloat = 2
                let segGap: CGFloat = 1.5
                let bw = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
                let sh = (size.height - segGap * CGFloat(segments - 1)) / CGFloat(segments)
                for (i, v) in bands.enumerated() {
                    let lit = Int((CGFloat(v) * CGFloat(segments)).rounded())
                    for s in 0..<segments {
                        let y = size.height - CGFloat(s + 1) * sh - CGFloat(s) * segGap
                        let rect = CGRect(x: CGFloat(i) * (bw + gap), y: y, width: bw, height: sh)
                        let c: Color = s >= segments - 1 ? Retro.red : s >= segments - 3 ? Retro.amber : Retro.lcdGreen
                        gc.fill(Path(rect), with: .color(s < lit ? c : c.opacity(0.08)))
                    }
                }
            }
        }
    }
}

// MARK: - VU meter

struct VUMeter: View {
    let channel: String
    let level: () -> Float
    @Environment(\.visualsActive) private var visualsActive

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !visualsActive)) { tl in
            let v = Double(level())
            Canvas { gc, size in
                _ = tl.date
                let face = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4)
                gc.fill(face, with: .linearGradient(
                    Gradient(colors: [Color(red: 1, green: 0.91, blue: 0.68), Color(red: 0.96, green: 0.68, blue: 0.30)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                ))
                gc.clip(to: face)

                let pivot = CGPoint(x: size.width / 2, y: size.height * 1.12)
                let r = size.height * 0.92
                let ink = Color.black.opacity(0.75)
                func pt(_ deg: Double, _ radius: CGFloat) -> CGPoint {
                    let a = deg * .pi / 180
                    return CGPoint(x: pivot.x + radius * CGFloat(sin(a)), y: pivot.y - radius * CGFloat(cos(a)))
                }
                func angle(_ db: Double) -> Double { -48 + (db + 20) / 23 * 96 }
                func arc(_ a: Double, _ b: Double, _ radius: CGFloat) -> Path {
                    var p = Path()
                    p.move(to: pt(a, radius))
                    var d = a
                    while d < b { d = min(d + 2, b); p.addLine(to: pt(d, radius)) }
                    return p
                }

                gc.stroke(arc(angle(-20), angle(0), r * 0.8), with: .color(ink), lineWidth: 1)
                gc.stroke(arc(angle(0), angle(3), r * 0.8), with: .color(Retro.red), lineWidth: 3)
                for db: Double in [-20, -10, -7, -5, -3, -2, -1, 0, 1, 2, 3] {
                    var tick = Path()
                    tick.move(to: pt(angle(db), r * 0.8))
                    tick.addLine(to: pt(angle(db), r * 0.88))
                    gc.stroke(tick, with: .color(db > 0 ? Retro.red : ink), lineWidth: 1)
                }
                for (db, label) in [(-20.0, "20"), (-10, "10"), (-5, "5"), (0, "0"), (3, "+3")] {
                    gc.draw(
                        Text(label).font(.system(size: 7, weight: .semibold)).foregroundStyle(db > 0 ? Retro.red : ink),
                        at: pt(angle(db), r * 0.97)
                    )
                }
                gc.draw(
                    Text("VU").font(.system(size: 11, weight: .bold, design: .serif)).foregroundStyle(ink),
                    at: CGPoint(x: size.width / 2, y: size.height * 0.6)
                )
                gc.draw(
                    Text(channel).font(.system(size: 8, weight: .heavy)).foregroundStyle(ink),
                    at: CGPoint(x: 10, y: size.height - 9)
                )

                var needle = Path()
                needle.move(to: pivot)
                needle.addLine(to: pt(-48 + v * 96, r * 0.92))
                gc.stroke(needle, with: .color(.black.opacity(0.85)), lineWidth: 1.2)
            }
        }
        .overlay(
            LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .allowsHitTesting(false)
        )
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.65), lineWidth: 1.5))
        .shadow(color: Retro.amber.opacity(0.35), radius: 6)
    }
}

// MARK: - Controls

/// Aluminium push-key. `latched` keeps it pressed down (like a cassette PLAY key).
struct RetroKeyStyle: ButtonStyle {
    var latched = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || latched
        return configuration.label
            .lineLimit(1)
            .font(.system(size: 10, weight: .heavy).width(.expanded))
            .foregroundStyle(Color.black.opacity(0.75))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(
                        colors: down ? [Color(white: 0.60), Color(white: 0.73)] : [Color(white: 0.95), Color(white: 0.70)],
                        startPoint: .top, endPoint: .bottom
                    ))
            )
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.black.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(down ? 0.15 : 0.45), radius: down ? 0.5 : 1.5, y: down ? 0.5 : 2)
            .offset(y: down ? 1.5 : 0)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.08), value: down)
    }
}

/// Small key with an LED that lights when the function is on.
struct LEDButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Circle()
                    .fill(isOn ? Retro.amber : Color(white: 0.3))
                    .frame(width: 6, height: 6)
                    .shadow(color: isOn ? Retro.amber : .clear, radius: 4)
                Text(title).font(.system(size: 8, weight: .heavy).width(.expanded)).lineLimit(1)
            }
            .frame(minWidth: 30)
        }
        .buttonStyle(RetroKeyStyle())
    }
}

/// Rotary knob. Drag up/down to turn it.
struct Knob: View {
    @Binding var value: Double // 0...1
    var label: String
    var size: CGFloat = 54
    @State private var startValue: Double?

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                ForEach(0..<11, id: \.self) { i in
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: 1.5, height: 4)
                        .offset(y: -(size / 2 + 7))
                        .rotationEffect(.degrees(-135 + Double(i) * 27))
                }
                Circle()
                    .fill(RadialGradient(colors: [Color(white: 0.28), Color(white: 0.06)], center: .center, startRadius: 0, endRadius: size * 0.6))
                    .frame(width: size + 4, height: size + 4)
                Circle()
                    .fill(AngularGradient(
                        colors: [Color(white: 0.9), Color(white: 0.55), Color(white: 0.92), Color(white: 0.5), Color(white: 0.9)],
                        center: .center
                    ))
                    .frame(width: size * 0.86, height: size * 0.86)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 2)
                Circle()
                    .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.7)], startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.62, height: size * 0.62)
                Capsule()
                    .fill(Retro.amber)
                    .frame(width: 3, height: size * 0.2)
                    .shadow(color: Retro.amber, radius: 3)
                    .offset(y: -size * 0.26)
                    .rotationEffect(.degrees(-135 + value * 270))
            }
            .frame(width: size + 18, height: size + 18)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if startValue == nil { startValue = value }
                        value = min(max(startValue! - Double(g.translation.height) / 150, 0), 1)
                    }
                    .onEnded { _ in startValue = nil }
            )
            Text(label).engraved()
        }
    }
}

/// Horizontal fader with an aluminium cap. `value` is 0...1.
struct RetroSlider: View {
    @Binding var value: Double
    var onEditingChanged: (Bool) -> Void = { _ in }
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = CGFloat(min(max(value, 0), 1)) * (w - 22) + 11
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.black.opacity(0.75))
                    .frame(height: 6)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.4), lineWidth: 0.5).offset(y: 0.5))
                RoundedRectangle(cornerRadius: 3)
                    .fill(Retro.amber)
                    .frame(width: max(x, 0), height: 4)
                    .padding(.leading, 1)
                    .shadow(color: Retro.amber.opacity(0.8), radius: 3)
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.62)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 22, height: 18)
                    .overlay(Rectangle().fill(.black.opacity(0.55)).frame(width: 2, height: 10))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1.5)
                    .offset(x: x - 11)
            }
            .frame(width: w, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging { dragging = true; onEditingChanged(true) }
                        value = Double(min(max((g.location.x - 11) / (w - 22), 0), 1))
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 22)
    }
}

// MARK: - Cassette

struct CassetteWindow: View {
    let title: String
    let artist: String
    let progress: Double
    let playing: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.black, Color(white: 0.55)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                )

            VStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Retro.handwriting(15)).foregroundStyle(Retro.ink).lineLimit(1)
                    Text(artist).font(Retro.handwriting(11)).foregroundStyle(Retro.ink.opacity(0.75)).lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.top, 3)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .bottom) {
                    ZStack(alignment: .bottom) {
                        Retro.cream
                        HStack(spacing: 0) { Retro.amber; Color(red: 0.86, green: 0.32, blue: 0.14) }.frame(height: 5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))

                ReelsView(progress: progress, playing: playing)
            }
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
            )
            .padding(8)

            LinearGradient(colors: [.white.opacity(0.13), .clear, .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .allowsHitTesting(false)
        }
    }
}

/// Two tape reels; the left pack shrinks and the right one grows as the song plays.
struct ReelsView: View {
    let progress: Double
    let playing: Bool
    @Environment(\.visualsActive) private var visualsActive

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || !visualsActive)) { tl in
            Canvas { gc, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let window = Path(
                    roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.1, dy: 1),
                    cornerRadius: size.height / 2
                )
                gc.fill(window, with: .color(Color(red: 0.09, green: 0.07, blue: 0.06)))
                gc.clip(to: window)

                let cy = size.height / 2
                let hubR = min(size.height * 0.24, 14)
                let maxR = size.height * 0.62
                let p = CGFloat(min(max(progress, 0), 1))
                let reels: [(CGFloat, CGFloat)] = [
                    (size.width * 0.3, hubR + (maxR - hubR) * sqrt(1 - p)),
                    (size.width * 0.7, hubR + (maxR - hubR) * sqrt(p)),
                ]
                for (cx, r) in reels {
                    gc.fill(
                        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)),
                        with: .color(Color(red: 0.30, green: 0.18, blue: 0.11))
                    )
                    gc.fill(
                        Path(ellipseIn: CGRect(x: cx - hubR, y: cy - hubR, width: 2 * hubR, height: 2 * hubR)),
                        with: .color(Retro.cream)
                    )
                    let angle = -t * 5 / Double(r / hubR)
                    var hub = gc
                    hub.translateBy(x: cx, y: cy)
                    hub.rotate(by: .radians(angle))
                    for i in 0..<6 {
                        var tooth = hub
                        tooth.rotate(by: .radians(Double(i) * .pi / 3))
                        tooth.fill(Path(CGRect(x: -1.5, y: -hubR * 0.95, width: 3, height: hubR * 0.42)), with: .color(Color(white: 0.2)))
                    }
                    hub.fill(
                        Path(ellipseIn: CGRect(x: -hubR * 0.35, y: -hubR * 0.35, width: hubR * 0.7, height: hubR * 0.7)),
                        with: .color(Color(white: 0.15))
                    )
                }
            }
        }
    }
}

// MARK: - Vinyl

struct VinylDisc: View {
    var body: some View {
        Canvas { gc, size in
            let d = min(size.width, size.height)
            let rect = CGRect(x: (size.width - d) / 2, y: (size.height - d) / 2, width: d, height: d)
            gc.fill(Path(ellipseIn: rect), with: .color(Color(white: 0.05)))
            var inset: CGFloat = d * 0.04
            while inset < d * 0.33 {
                gc.stroke(Path(ellipseIn: rect.insetBy(dx: inset, dy: inset)), with: .color(.white.opacity(0.06)), lineWidth: 0.5)
                inset += 2.5
            }
            gc.fill(Path(ellipseIn: rect.insetBy(dx: d * 0.34, dy: d * 0.34)), with: .color(Retro.amber))
            gc.fill(Path(ellipseIn: rect.insetBy(dx: d * 0.485, dy: d * 0.485)), with: .color(.black))
        }
        .overlay(
            AngularGradient(colors: [.clear, .white.opacity(0.12), .clear, .white.opacity(0.08), .clear], center: .center)
                .clipShape(Circle())
        )
    }
}
