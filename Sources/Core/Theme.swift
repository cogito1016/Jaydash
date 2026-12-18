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

enum Palette {
    static let cpu = Color(red: 0.32, green: 0.86, blue: 0.62)
    static let gpu = Color(red: 0.72, green: 0.56, blue: 1.00)
    static let mem = Color(red: 0.38, green: 0.70, blue: 1.00)
    static let netIn = Color(red: 0.30, green: 0.85, blue: 0.95)
    static let netOut = Color(red: 1.00, green: 0.55, blue: 0.72)
    static let diskR = Color(red: 1.00, green: 0.82, blue: 0.38)
    static let diskW = Color(red: 1.00, green: 0.55, blue: 0.35)

    static let accent = Color(red: 0.42, green: 0.66, blue: 1.00)
    static let ok = Color(red: 0.34, green: 0.86, blue: 0.54)
    static let warn = Color(red: 1.00, green: 0.72, blue: 0.30)
    static let danger = Color(red: 1.00, green: 0.40, blue: 0.37)

    static let text1 = Color.white.opacity(0.94)
    static let text2 = Color.white.opacity(0.62)
    static let text3 = Color.white.opacity(0.40)

    static let card = Color.white.opacity(0.06)
    static let cardStroke = Color.white.opacity(0.07)
    static let track = Color.white.opacity(0.08)
    static let hairline = Color.white.opacity(0.08)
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
                .background(Circle().fill(Color.white.opacity(0.07)))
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
                        .background(Circle().fill(Color.white.opacity(0.06)))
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
                        .background(Capsule().fill(selected ? Color.white.opacity(0.14) : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2 * k)
        .background(Capsule().fill(Color.white.opacity(0.05)))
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
