import AppKit

// Draws Jaydash's app icon (1024x1024 PNG): three stacked cards for schedule, system and terminal,
// i.e. "what you glance at all day, in one panel".
// Regenerate Resources/AppIcon.icns:
//   swiftc -O scripts/make_icon.swift -o /tmp/make_icon && /tmp/make_icon /tmp/icon.png
//   mkdir -p /tmp/AppIcon.iconset && for n in 16 32 128 256 512; do
//     sips -z $n $n /tmp/icon.png --out /tmp/AppIcon.iconset/icon_${n}x${n}.png
//     sips -z $((n*2)) $((n*2)) /tmp/icon.png --out /tmp/AppIcon.iconset/icon_${n}x${n}@2x.png
//   done
//   iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns

let S: CGFloat = 1024
let accent = NSColor(red: 0.42, green: 0.66, blue: 1.00, alpha: 1)
let green  = NSColor(red: 0.36, green: 0.84, blue: 0.56, alpha: 1)
let amber  = NSColor(red: 1.00, green: 0.75, blue: 0.33, alpha: 1)

func base(_ draw: () -> Void) -> NSImage {
    let img = NSImage(size: NSSize(width: S, height: S))
    img.lockFocus()
    let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.35); sh.shadowBlurRadius = 28; sh.shadowOffset = NSSize(width: 0, height: -12); sh.set()
    NSColor.black.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor(red: 0.16, green: 0.19, blue: 0.27, alpha: 1), NSColor(red: 0.07, green: 0.08, blue: 0.12, alpha: 1)])!.draw(in: path, angle: -90)
    NSColor.white.withAlphaComponent(0.10).setStroke(); path.lineWidth = 3; path.stroke()
    NSGraphicsContext.saveGraphicsState(); path.addClip(); draw(); NSGraphicsContext.restoreGraphicsState()
    img.unlockFocus()
    return img
}

func symbol(_ name: String, _ color: NSColor, in r: NSRect, weight: NSFont.Weight = .bold) {
    let cfg = NSImage.SymbolConfiguration(pointSize: 300, weight: weight).applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { fatalError(name) }
    let k = min(r.width / s.size.width, r.height / s.size.height)
    let w = s.size.width * k, h = s.size.height * k
    s.draw(in: NSRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
}

func card(_ r: NSRect, _ fill: NSColor, radius: CGFloat = 44) {
    let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    fill.setFill(); p.fill()
}

// 1. Three stacked cards: schedule / system / terminal = "everything in one place"
let stack = base {
    let x: CGFloat = 230, w: CGFloat = 564, h: CGFloat = 168, gap: CGFloat = 40
    let rows: [(String, NSColor)] = [("calendar", accent), ("waveform.path.ecg", green), ("apple.terminal", amber)]
    for (i, (name, c)) in rows.enumerated() {
        let y = 708 - CGFloat(i) * (h + gap) - h + 40
        let r = NSRect(x: x, y: y, width: w, height: h)
        card(r, NSColor.white.withAlphaComponent(0.09))
        symbol(name, c, in: NSRect(x: r.minX + 40, y: r.minY + 34, width: 100, height: 100))
        // content lines
        let l1 = NSRect(x: r.minX + 180, y: r.midY + 10, width: 300, height: 26)
        let l2 = NSRect(x: r.minX + 180, y: r.midY - 40, width: 200, height: 26)
        card(l1, NSColor.white.withAlphaComponent(0.55), radius: 13)
        card(l2, NSColor.white.withAlphaComponent(0.25), radius: 13)
    }
}

let rep = NSBitmapImageRep(data: stack.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
