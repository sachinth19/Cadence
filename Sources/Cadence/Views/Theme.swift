import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case pitchBlack, normal, retro, synthwave, terminal, paper
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pitchBlack: return "Pitch Black"
        case .normal: return "Normal"
        case .retro: return "Retro Deck"
        case .synthwave: return "Synthwave"
        case .terminal: return "Terminal"
        case .paper: return "Paper"
        }
    }

    /// nil = follow the system's light/dark setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .normal: return nil
        case .pitchBlack, .retro, .synthwave, .terminal, .paper: return .dark
        }
    }

    /// ⌃⌘ + this key switches to the theme.
    var shortcut: KeyEquivalent {
        switch self {
        case .pitchBlack: return "1"
        case .normal: return "2"
        case .retro: return "3"
        case .synthwave: return "4"
        case .terminal: return "5"
        case .paper: return "6"
        }
    }
}

/// Colours and fonts for the current theme. Read it with `@Environment(\.palette)`.
struct Palette {
    let theme: AppTheme
    /// Background behind lists and grids (nil = the system's default).
    let background: Color?
    let sidebar: Color?
    let text: Color
    let secondaryText: Color
    var accent: Color
    let numbers: Color
    let listFont: Font
    let headingFont: Font
    /// Glow radius for accent text (0 = none).
    let glow: CGFloat
    let buttonFill: Color
    let buttonText: Color
    let toolbar: Color?
    let barBackground: AnyShapeStyle
    let barLine: Color
    /// Colours across the visualizer, left to right.
    let visualizer: [Color]
    let eqPanel: Color

    var isRetro: Bool { theme == .retro }
    var isPitchBlack: Bool { theme == .pitchBlack }
    var isTerminal: Bool { theme == .terminal }
    var isSynthwave: Bool { theme == .synthwave }
    var isPaper: Bool { theme == .paper }

    static func of(_ theme: AppTheme) -> Palette {
        switch theme {
        case .retro:
            return Palette(
                theme: theme, background: Retro.screen, sidebar: Retro.sidebar,
                text: Retro.cream, secondaryText: Retro.cream.opacity(0.6), accent: Retro.amber,
                numbers: Retro.lcdGreen.opacity(0.8), listFont: Retro.list,
                headingFont: Retro.display(30), glow: 3,
                buttonFill: Color(white: 0.85), buttonText: .black, toolbar: nil,
                barBackground: AnyShapeStyle(Retro.screen), barLine: .black,
                visualizer: [Retro.lcdGreen, Retro.amber, Retro.red], eqPanel: Color(white: 0.09)
            )
        case .pitchBlack:
            return Palette(
                theme: theme, background: .black, sidebar: Color(white: 0.025),
                text: Color(white: 0.93), secondaryText: Color(white: 0.5), accent: .white,
                numbers: Color(white: 0.45), listFont: .system(size: 13),
                headingFont: .system(size: 30, weight: .bold), glow: 0,
                buttonFill: .white, buttonText: .black, toolbar: .black,
                barBackground: AnyShapeStyle(Color.black), barLine: Color.white.opacity(0.08),
                visualizer: [.white], eqPanel: Color(white: 0.06)
            )
        case .normal:
            return Palette(
                theme: theme, background: nil, sidebar: nil,
                text: .primary, secondaryText: .secondary, accent: .accentColor,
                numbers: .secondary, listFont: .system(size: 13),
                headingFont: .largeTitle.bold(), glow: 0,
                buttonFill: .accentColor, buttonText: .white, toolbar: nil,
                barBackground: AnyShapeStyle(.bar), barLine: .clear,
                visualizer: [.accentColor], eqPanel: Color.secondary.opacity(0.08)
            )
        case .synthwave:
            let pink = Color(red: 1.0, green: 0.22, blue: 0.62)
            let cyan = Color(red: 0.25, green: 0.92, blue: 1.0)
            let purple = Color(red: 0.62, green: 0.32, blue: 1.0)
            return Palette(
                theme: theme,
                background: Color(red: 0.075, green: 0.03, blue: 0.13),
                sidebar: Color(red: 0.10, green: 0.035, blue: 0.17),
                text: Color(red: 0.98, green: 0.92, blue: 1.0),
                secondaryText: Color(red: 0.72, green: 0.62, blue: 0.95),
                accent: pink, numbers: cyan,
                listFont: .system(size: 13, design: .rounded),
                headingFont: .system(size: 32, weight: .heavy, design: .rounded).italic(), glow: 6,
                buttonFill: pink, buttonText: .white,
                toolbar: Color(red: 0.10, green: 0.035, blue: 0.17),
                barBackground: AnyShapeStyle(LinearGradient(
                    colors: [Color(red: 0.16, green: 0.04, blue: 0.26), Color(red: 0.05, green: 0.02, blue: 0.12)],
                    startPoint: .top, endPoint: .bottom
                )),
                barLine: pink,
                visualizer: [pink, purple, cyan],
                eqPanel: Color(red: 0.05, green: 0.02, blue: 0.10)
            )
        case .terminal:
            let green = Color(red: 0.25, green: 1.0, blue: 0.45)
            return Palette(
                theme: theme,
                background: Color(red: 0.0, green: 0.035, blue: 0.012),
                sidebar: Color(red: 0.0, green: 0.05, blue: 0.018),
                text: green.opacity(0.92), secondaryText: green.opacity(0.55),
                accent: green, numbers: green.opacity(0.7),
                listFont: .system(size: 12.5, design: .monospaced),
                headingFont: .system(size: 26, weight: .bold, design: .monospaced), glow: 3,
                buttonFill: green, buttonText: .black,
                toolbar: Color(red: 0.0, green: 0.035, blue: 0.012),
                barBackground: AnyShapeStyle(Color(red: 0.0, green: 0.05, blue: 0.018)),
                barLine: green.opacity(0.5),
                visualizer: [green],
                eqPanel: Color(red: 0.0, green: 0.05, blue: 0.018)
            )
        case .paper:
            return Palette(
                theme: theme,
                background: Paper.sheet, sidebar: Paper.sidebar,
                text: Paper.chalk, secondaryText: Paper.chalk.opacity(0.55),
                accent: Paper.red, numbers: Paper.chalk.opacity(0.6),
                listFont: .system(size: 13, design: .serif),
                headingFont: Paper.hand(32), glow: 0,
                buttonFill: Paper.chalk, buttonText: Paper.sheet,
                toolbar: Paper.sheet,
                barBackground: AnyShapeStyle(Paper.sidebar),
                barLine: Paper.chalk.opacity(0.22),
                visualizer: [Paper.chalk, Paper.red],
                eqPanel: Paper.raised
            )
        }
    }

    /// Visualizer colour for bar `i` of `count`.
    func visualizerColor(_ i: Int, of count: Int) -> Color {
        guard visualizer.count > 1, count > 1 else { return visualizer.first ?? accent }
        let pos = Double(i) / Double(count - 1) * Double(visualizer.count - 1)
        return visualizer[min(Int(pos.rounded()), visualizer.count - 1)]
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.of(.retro)
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// User-chosen accent colour; `.theme` keeps each theme's own.
enum AccentChoice: String, CaseIterable, Identifiable {
    case theme, blue, purple, pink, red, orange, yellow, green, teal, graphite
    var id: String { rawValue }

    var title: String { self == .theme ? "Theme Default" : rawValue.capitalized }

    var color: Color? {
        switch self {
        case .theme: return nil
        case .blue: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .purple: return Color(red: 0.69, green: 0.32, blue: 0.87)
        case .pink: return Color(red: 1.0, green: 0.22, blue: 0.62)
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .orange: return Color(red: 1.0, green: 0.62, blue: 0.04)
        case .yellow: return Color(red: 1.0, green: 0.84, blue: 0.04)
        case .green: return Color(red: 0.2, green: 0.84, blue: 0.29)
        case .teal: return Color(red: 0.25, green: 0.78, blue: 0.85)
        case .graphite: return Color(white: 0.6)
        }
    }
}

private struct VisualsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while the window showing these views is fully hidden; animations pause to save battery.
    var visualsActive: Bool {
        get { self[VisualsActiveKey.self] }
        set { self[VisualsActiveKey.self] = newValue }
    }
}

extension View {
    /// Applies a theme's palette, light/dark appearance and accent colour.
    func themed(_ theme: AppTheme, accent: Color? = nil) -> some View {
        var pal = Palette.of(theme)
        if let accent { pal.accent = accent }
        return self
            .environment(\.palette, pal)
            .preferredColorScheme(theme.colorScheme)
            .tint(pal.accent)
    }

    /// Replaces a list/table background, or leaves the system default when `color` is nil.
    @ViewBuilder
    func listBackground(_ color: Color?) -> some View {
        if let color {
            self.scrollContentBackground(.hidden).background(color)
        } else {
            self
        }
    }

    /// Page headings: glowing accent text in the neon themes, plain text otherwise.
    @ViewBuilder
    func headingStyle(_ pal: Palette) -> some View {
        if pal.glow > 0 {
            self.font(pal.headingFont).accentGlow(pal)
        } else {
            self.font(pal.headingFont).foregroundStyle(pal.text)
        }
    }

    /// Accent text with the theme's glow (none in Normal / Pitch Black).
    func accentGlow(_ pal: Palette) -> some View {
        foregroundStyle(pal.accent).shadow(color: pal.accent.opacity(pal.glow > 0 ? 0.7 : 0), radius: pal.glow)
    }
}

/// Theme-matched push button.
struct AdaptiveKeyStyle: ButtonStyle {
    @Environment(\.palette) private var pal

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        switch pal.theme {
        case .retro:
            RetroKeyStyle().makeBody(configuration: configuration)
        case .terminal:
            // [ BUTTON ] — outlined, fills green while pressed
            configuration.label
                .lineLimit(1)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(configuration.isPressed ? Color.black : pal.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Rectangle().fill(configuration.isPressed ? pal.accent : Color.clear))
                .overlay(Rectangle().strokeBorder(pal.accent, lineWidth: 1.5))
                .shadow(color: pal.accent.opacity(0.6), radius: 3)
                .contentShape(Rectangle())
        case .synthwave:
            configuration.label
                .lineLimit(1)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(LinearGradient(
                        colors: [pal.accent, Color(red: 0.55, green: 0.25, blue: 1.0)],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .opacity(configuration.isPressed ? 0.7 : 1)
                )
                .shadow(color: pal.accent.opacity(0.7), radius: configuration.isPressed ? 3 : 8)
                .contentShape(Capsule())
        case .paper:
            // Chalk outline, drawn twice slightly apart so it looks hand-drawn.
            configuration.label
                .lineLimit(1)
                .font(Paper.hand(14))
                .foregroundStyle(configuration.isPressed ? Paper.red : Paper.chalk)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Paper.chalk.opacity(0.75), lineWidth: 1.3)
                        RoundedRectangle(cornerRadius: 9).strokeBorder(Paper.chalk.opacity(0.3), lineWidth: 1)
                            .rotationEffect(.degrees(-0.8))
                            .offset(x: 1, y: 0.6)
                    }
                }
                .contentShape(Rectangle())
        case .pitchBlack, .normal:
            configuration.label
                .lineLimit(1)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(pal.buttonText)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(pal.buttonFill.opacity(configuration.isPressed ? 0.65 : 1)))
                .contentShape(Capsule())
        }
    }
}

/// The small visualizer at the top right of the window.
struct MiniVisualizer: View {
    @Environment(Player.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.palette) private var pal
    @Environment(\.visualsActive) private var visualsActive

    var body: some View {
        if ui.waveVisualizer && !pal.isRetro {
            WaveView(lineWidth: 1.5, gain: 2.5)
        } else if pal.isRetro {
            SpectrumView(analyzer: player.analyzer, segments: 6)
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
        } else {
            let pal = self.pal
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !visualsActive)) { tl in
                let bands = player.analyzer.readBands()
                Canvas { gc, size in
                    _ = tl.date
                    let n = bands.count
                    let gap: CGFloat = 2
                    let bw = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
                    for (i, v) in bands.enumerated() {
                        let color = pal.visualizerColor(i, of: n)
                        let h = max(2, CGFloat(v) * size.height)
                        if pal.isTerminal {
                            // block characters, bottom-up
                            let rect = CGRect(x: CGFloat(i) * (bw + gap), y: size.height - h, width: bw, height: h)
                            gc.fill(Path(rect), with: .color(color.opacity(0.4 + 0.6 * Double(v))))
                        } else {
                            let rect = CGRect(x: CGFloat(i) * (bw + gap), y: (size.height - h) / 2, width: bw, height: h)
                            gc.fill(
                                Path(roundedRect: rect, cornerRadius: bw / 2),
                                with: .color(color.opacity(0.35 + 0.65 * Double(v)))
                            )
                        }
                    }
                }
            }
            .shadow(color: (pal.visualizer.first ?? pal.accent).opacity(pal.glow > 0 ? 0.6 : 0), radius: pal.glow)
        }
    }
}

/// A sunset-and-grid backdrop for the Synthwave theme's player bar.
struct SynthwaveGrid: View {
    var body: some View {
        Canvas { gc, size in
            let horizon = size.height * 0.35
            let pink = Color(red: 1.0, green: 0.22, blue: 0.62)
            // horizontal lines, closer together near the horizon
            for i in 1...6 {
                let t = Double(i) / 6
                let y = horizon + (size.height - horizon) * CGFloat(t * t)
                gc.stroke(
                    Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) },
                    with: .color(pink.opacity(0.18)), lineWidth: 1
                )
            }
            // vertical lines converging on the centre of the horizon
            let cx = size.width / 2
            for i in -24...24 {
                let x = cx + CGFloat(i) * 60
                gc.stroke(
                    Path { p in
                        p.move(to: CGPoint(x: cx + CGFloat(i) * 6, y: horizon))
                        p.addLine(to: CGPoint(x: x, y: size.height))
                    },
                    with: .color(pink.opacity(0.14)), lineWidth: 1
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// Colours and fonts for the Paper theme: chalk and red ink on dark paper.
enum Paper {
    static let sheet = Color(red: 0.125, green: 0.115, blue: 0.105)
    static let sidebar = Color(red: 0.10, green: 0.092, blue: 0.085)
    static let raised = Color(red: 0.16, green: 0.148, blue: 0.135)
    static let chalk = Color(red: 0.93, green: 0.90, blue: 0.83)
    static let red = Color(red: 0.90, green: 0.31, blue: 0.24)

    static func hand(_ size: CGFloat) -> Font { .custom("Noteworthy-Bold", size: size) }
}

/// Fibres and specks of dark paper. Drawn from a fixed seed, so it doesn't change between frames.
struct PaperGrain: View {
    var body: some View {
        Canvas { gc, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31)
            }
            let specks = Int(size.width * size.height / 900)
            for _ in 0..<min(specks, 6000) {
                let x = next() * size.width, y = next() * size.height
                let r = 0.4 + next() * 0.9
                let light = next() > 0.5
                gc.fill(
                    Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                    with: .color(light ? Paper.chalk.opacity(0.05) : Color.black.opacity(0.18))
                )
            }
            for _ in 0..<min(specks / 12, 400) {
                let x = next() * size.width, y = next() * size.height
                let len = 4 + next() * 10
                let angle = next() * .pi
                var p = Path()
                p.move(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + cos(angle) * len, y: y + sin(angle) * len))
                gc.stroke(p, with: .color(Paper.chalk.opacity(0.035)), lineWidth: 0.6)
            }
        }
        .allowsHitTesting(false)
        .drawingGroup()
    }
}
