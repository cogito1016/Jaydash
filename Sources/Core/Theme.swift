import SwiftUI
import AppKit

// MARK: - Theme

/// Color theme. `.system` follows Light/Dark in macOS settings, live.
enum AppTheme: String, CaseIterable {
    case system, dark, light

    /// nil lets the panel inherit the system appearance
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

// MARK: - Colors

extension NSColor {
    /// A color that resolves per appearance: `dark` under Dark Aqua, `light` otherwise
    static func themed(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

extension Color {
    static func themed(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: .themed(dark: dark, light: light))
    }
}

/// AppKit versions of the palette, for text views, layers and custom drawing
enum NSPalette {
    /// Panel background and border
    static let panel = NSColor.themed(dark: .rgb(0.086, 0.090, 0.102), light: .rgb(0.945, 0.945, 0.957))
    static let panelBorder = NSColor.themed(dark: NSColor(white: 1, alpha: 0.09), light: NSColor(white: 0, alpha: 0.12))
    /// Resize/drag handles
    static let handle = NSColor.themed(dark: NSColor(white: 1, alpha: 0.18), light: NSColor(white: 0, alpha: 0.18))

    static let accent = NSColor.themed(dark: .rgb(0.42, 0.66, 1.00), light: .rgb(0.13, 0.42, 0.90))
    static let ok = NSColor.themed(dark: .rgb(0.34, 0.86, 0.54), light: .rgb(0.12, 0.58, 0.30))
    static let warn = NSColor.themed(dark: .rgb(1.00, 0.72, 0.30), light: .rgb(0.80, 0.48, 0.00))
    static let danger = NSColor.themed(dark: .rgb(1.00, 0.40, 0.37), light: .rgb(0.86, 0.20, 0.18))

    /// Terminal background and default text
    static let terminalBG = NSColor.themed(dark: .rgb(0.055, 0.059, 0.071), light: .rgb(0.995, 0.995, 1.0))
    static let terminalFG = NSColor.themed(dark: NSColor(white: 0.88, alpha: 1), light: NSColor(white: 0.13, alpha: 1))
}

enum Palette {
    static let cpu = Color.themed(dark: .rgb(0.32, 0.86, 0.62), light: .rgb(0.06, 0.60, 0.40))
    static let gpu = Color.themed(dark: .rgb(0.72, 0.56, 1.00), light: .rgb(0.50, 0.33, 0.90))
    static let mem = Color.themed(dark: .rgb(0.38, 0.70, 1.00), light: .rgb(0.13, 0.45, 0.90))
    static let netIn = Color.themed(dark: .rgb(0.30, 0.85, 0.95), light: .rgb(0.02, 0.56, 0.70))
    static let netOut = Color.themed(dark: .rgb(1.00, 0.55, 0.72), light: .rgb(0.86, 0.27, 0.50))
    static let diskR = Color.themed(dark: .rgb(1.00, 0.82, 0.38), light: .rgb(0.76, 0.54, 0.00))
    static let diskW = Color.themed(dark: .rgb(1.00, 0.55, 0.35), light: .rgb(0.88, 0.38, 0.12))

    static let accent = Color(nsColor: NSPalette.accent)
    static let ok = Color(nsColor: NSPalette.ok)
    static let warn = Color(nsColor: NSPalette.warn)
    static let danger = Color(nsColor: NSPalette.danger)

    static let text1 = Color.themed(dark: NSColor(white: 1, alpha: 0.94), light: NSColor(white: 0, alpha: 0.88))
    static let text2 = Color.themed(dark: NSColor(white: 1, alpha: 0.62), light: NSColor(white: 0, alpha: 0.60))
    static let text3 = Color.themed(dark: NSColor(white: 1, alpha: 0.40), light: NSColor(white: 0, alpha: 0.42))

    /// Light theme: white cards on the light gray panel
    static let card = Color.themed(dark: NSColor(white: 1, alpha: 0.06), light: NSColor(white: 1, alpha: 0.85))
    static let cardStroke = Color.themed(dark: NSColor(white: 1, alpha: 0.07), light: NSColor(white: 0, alpha: 0.08))
    static let track = Color.themed(dark: NSColor(white: 1, alpha: 0.08), light: NSColor(white: 0, alpha: 0.09))
    static let hairline = Color.themed(dark: NSColor(white: 1, alpha: 0.08), light: NSColor(white: 0, alpha: 0.09))

    /// Small control backgrounds (round buttons, chips, segmented controls), weakest to strongest
    static let fillWeak = Color.themed(dark: NSColor(white: 1, alpha: 0.05), light: NSColor(white: 0, alpha: 0.05))
    static let fill = Color.themed(dark: NSColor(white: 1, alpha: 0.07), light: NSColor(white: 0, alpha: 0.06))
    static let fillStrong = Color.themed(dark: NSColor(white: 1, alpha: 0.14), light: NSColor(white: 0, alpha: 0.10))
    /// Selected row or day
    static let selection = Color.themed(dark: NSColor(white: 1, alpha: 0.10), light: NSColor(white: 0, alpha: 0.08))
    static let handle = Color(nsColor: NSPalette.handle)
    /// Neutral status dot (stopped containers)
    static let neutral = Color.themed(dark: NSColor(white: 1, alpha: 0.25), light: NSColor(white: 0, alpha: 0.25))

    static let terminalBG = Color(nsColor: NSPalette.terminalBG)
    static let terminalFG = Color(nsColor: NSPalette.terminalFG)
    /// Memo editor background
    static let editorBG = Color.themed(dark: NSColor(white: 0, alpha: 0.25), light: NSColor(white: 1, alpha: 0.9))
}

func levelColor(_ v: Double, base: Color) -> Color {
    v >= 0.85 ? Palette.danger : (v >= 0.6 ? Palette.warn : base)
}

// MARK: - Fonts

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
    static func num(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

// MARK: - Formatting

func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

func gib(_ bytes: UInt64, digits: Int = 1) -> String {
    String(format: "%.\(digits)f", Double(bytes) / 1_073_741_824)
}

func fmtRate(_ bps: Double) -> String {
    let units = ["B/s", "KB/s", "MB/s", "GB/s"]
    var v = max(bps, 0)
    var i = 0
    while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
    let num = i == 0 ? String(format: "%.0f", v) : String(format: v < 10 ? "%.1f" : "%.0f", v)
    return num + " " + units[i]
}

func fmtMem(_ bytes: UInt64) -> String {
    let mb = Double(bytes) / 1_048_576
    return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
}

enum Fmt {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    static var longDate: DateFormatter { localized("long", S.longDateFormat) }
    static var shortDate: DateFormatter { localized("short", S.shortDateFormat) }
    static var monthTitle: DateFormatter { localized("month", S.monthTitleFormat) }

    static func duration(minutes m: Int) -> String { S.duration(minutes: m) }

    /// Formatters for the current UI language, cached per language (main thread only)
    private static var cache: [String: DateFormatter] = [:]

    private static func localized(_ name: String, _ format: String) -> DateFormatter {
        let key = name + "." + L10n.code
        if let f = cache[key] { return f }
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = format
        cache[key] = f
        return f
    }
}

// MARK: - Scale

private struct HUDScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var hudScale: CGFloat {
        get { self[HUDScaleKey.self] }
        set { self[HUDScaleKey.self] = newValue }
    }
}

// MARK: - Card

struct CardBackground: ViewModifier {
    @Environment(\.hudScale) private var k
    var padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding * k)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10 * k, style: .continuous).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 10 * k, style: .continuous)
                .strokeBorder(Palette.cardStroke, lineWidth: 0.5))
    }
}

extension View {
    func card(padding: CGFloat = 10) -> some View { modifier(CardBackground(padding: padding)) }
}

// MARK: - Charts

struct Sparkline: View {
    @Environment(\.hudScale) private var k
    let values: [Double]
    let maxValue: Double
    let color: Color
    var fill: Bool = true
    var capacity: Int = 60

    var body: some View {
        GeometryReader { g in
            ZStack {
                if fill {
                    area(g.size).fill(LinearGradient(colors: [color.opacity(0.32), color.opacity(0.0)],
                                                     startPoint: .top, endPoint: .bottom))
                }
                line(g.size).stroke(color, style: StrokeStyle(lineWidth: 1.3 * k, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func points(_ size: CGSize) -> [CGPoint] {
        guard values.count > 1, capacity > 1 else { return [] }
        let step = size.width / CGFloat(capacity - 1)
        let m = maxValue > 0 ? maxValue : 1
        return values.enumerated().map { i, v in
            let x = size.width - CGFloat(values.count - 1 - i) * step
            let y = size.height - CGFloat(min(max(v / m, 0), 1)) * (size.height - 2) - 1
            return CGPoint(x: x, y: y)
        }
    }

    private func line(_ size: CGSize) -> Path {
        var p = Path()
        let pts = points(size)
        guard let first = pts.first else { return p }
        p.move(to: first)
        for pt in pts.dropFirst() { p.addLine(to: pt) }
        return p
    }

    private func area(_ size: CGSize) -> Path {
        var p = line(size)
        let pts = points(size)
        guard let first = pts.first, let last = pts.last else { return p }
        p.addLine(to: CGPoint(x: last.x, y: size.height))
        p.addLine(to: CGPoint(x: first.x, y: size.height))
        p.closeSubpath()
        return p
    }
}

struct MeterBar: View {
    @Environment(\.hudScale) private var k
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule().fill(color).frame(width: max(2 * k, g.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
        .frame(height: 4 * k)
    }
}

// MARK: - Controls

struct IconButton: View {
    @Environment(\.hudScale) private var k
    let symbol: String
    var tint: Color = Palette.text2
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5 * k, weight: .bold))
                .foregroundColor(tint)
                .frame(width: 22 * k, height: 22 * k)
                .background(Circle().fill(Palette.fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Button that turns into a confirm label on the first click; a second click within 2.5 s runs the action
struct ConfirmButton: View {
    @Environment(\.hudScale) private var k
    let symbol: String
    let confirmLabel: String
    var help: String = ""
    let action: () -> Void
    @State private var armed = false

    var body: some View {
        Button {
            if armed {
                armed = false
                action()
            } else {
                armed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { armed = false }
            }
        } label: {
            Group {
                if armed {
                    Text(confirmLabel)
                        .font(.ui(10 * k, .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8 * k)
                        .frame(height: 22 * k)
                        .background(Capsule().fill(Palette.danger))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 9 * k, weight: .bold))
                        .foregroundColor(Palette.text3)
                        .frame(width: 22 * k, height: 22 * k)
                        .background(Circle().fill(Palette.fill))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct MiniSegment<T: Hashable>: View {
    @Environment(\.hudScale) private var k
    let options: [(T, String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let opt = options[i]
                let selected = selection == opt.0
                Button { selection = opt.0 } label: {
                    Text(opt.1)
                        .font(.ui(10 * k, .semibold))
                        .foregroundColor(selected ? Palette.text1 : Palette.text3)
                        .padding(.horizontal, 7 * k)
                        .frame(height: 18 * k)
                        .background(Capsule().fill(selected ? Palette.fillStrong : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2 * k)
        .background(Capsule().fill(Palette.fillWeak))
    }
}

struct EmptyState: View {
    @Environment(\.hudScale) private var k
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 8 * k) {
            Image(systemName: symbol)
                .font(.system(size: 12 * k, weight: .medium))
                .foregroundColor(Palette.text3)
            Text(text)
                .font(.ui(11.5 * k))
                .foregroundColor(Palette.text2)
            Spacer(minLength: 0)
        }
        .card(padding: 12)
    }
}
