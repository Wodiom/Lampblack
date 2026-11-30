// The DMG window's background: the Apps grid in the Dark icon style, every icon dark
// except three white ones that glare, over the drag from Lampblack to Applications.
//
// The grid holds made-up apps drawn here plus our own apps, never another company's
// icon. Lector, Spyglass and Viaduct come from tiles/, rendered from their AppIcon.icon
// with Icon Composer's ictool (rendition Dark, 128 pt at 2x).
//
// Finder draws the icons' names in black on any background and in either appearance,
// so each name sits on a light plate shaped like Finder's own label highlight.
// Drawn at 2x and saved at 144 dpi, so Finder shows it at its size in points.
//
// Usage: swift scripts/dmg/make-background.swift <output.png>
// The headline face is Cabinet Grotesk from the website repo; set LAMPBLACK_DISPLAY_FONT
// to another copy of cabinet-grotesk-800.woff2 if the repos aren't side by side.
// The geometry has to match the window and icon positions in scripts/make-dmg.sh.
import AppKit

let W = 640.0, H = 440.0
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-background.swift <output.png>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])

let fontURL = ProcessInfo.processInfo.environment["LAMPBLACK_DISPLAY_FONT"].map { URL(fileURLWithPath: $0) }
    ?? here.appendingPathComponent("../../../website/assets/fonts/cabinet-grotesk-800.woff2").standardizedFileURL
guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor],
      let display = descriptors.first else {
    FileHandle.standardError.write("FAILED: no Cabinet Grotesk at \(fontURL.path)\n".data(using: .utf8)!)
    exit(1)
}

func hex(_ v: UInt32, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255, alpha: alpha)
}
// Lampblack's palette, from the website: soot canvas, wool highlight.
let wool = hex(0xEDE6D8)
let woolDim = hex(0x9C917F)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * 2), pixelsHigh: Int(H * 2),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.imageInterpolation = .high

/// Coordinates below are top-down, like Finder's icon positions; this flips them.
func rect(x: Double, top: Double, width: Double, height: Double) -> NSRect {
    NSRect(x: x, y: H - top - height, width: width, height: height)
}

// Canvas: soot, a shade lighter at the bottom.
NSGradient(starting: hex(0x1A1714), ending: hex(0x0C0B09))!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)

// Headline.
let headlineFont = CTFontCreateWithFontDescriptor(display, 26, nil) as NSFont
func text(_ string: String, _ color: NSColor) -> NSAttributedString {
    NSAttributedString(string: string, attributes: [.font: headlineFont, .foregroundColor: color, .kern: -0.4])
}
let headline = NSMutableAttributedString(attributedString: text("Dark mode. ", wool))
headline.append(text("Except those three.", woolDim))
headline.draw(at: NSPoint(x: (W - headline.size().width) / 2, y: H - 40 - headline.size().height))

// MARK: Made-up apps

enum Glyph { case ring, waves, bars, bolt, drop, play, dots, bubble, star, crescent, plus, layers, page, peaks }

/// The glyph inside `box`, a square in flipped-back AppKit coordinates.
func draw(_ glyph: Glyph, in box: NSRect, _ color: NSColor) {
    let s = box.width, x = box.minX, y = box.minY
    func p(_ u: Double, _ v: Double) -> NSPoint { NSPoint(x: x + u * s, y: y + (1 - v) * s) }  // u, v top-down in 0...1
    color.setFill(); color.setStroke()
    let path = NSBezierPath()
    path.lineCapStyle = .round; path.lineJoinStyle = .round
    switch glyph {
    case .ring:
        path.appendOval(in: box.insetBy(dx: s * 0.1, dy: s * 0.1)); path.lineWidth = s * 0.16; path.stroke()
    case .waves:
        for row in 0..<3 {
            let v0 = 0.24 + Double(row) * 0.26
            path.move(to: p(0.04, v0))
            for i in 1...24 { let u = Double(i) / 24; path.line(to: p(0.04 + u * 0.92, v0 + sin(u * .pi * 2) * 0.07)) }
        }
        path.lineWidth = s * 0.11; path.stroke()
    case .bars:
        for (i, h) in [0.42, 0.68, 0.96].enumerated() {
            let bar = NSRect(x: x + (0.04 + Double(i) * 0.34) * s, y: y + 0.02 * s, width: s * 0.24, height: s * h)
            NSBezierPath(roundedRect: bar, xRadius: s * 0.06, yRadius: s * 0.06).fill()
        }
    case .bolt:
        for (u, v) in [(0.62, 0.0), (0.16, 0.56), (0.46, 0.56), (0.36, 1.0), (0.84, 0.4), (0.54, 0.4)] {
            path.isEmpty ? path.move(to: p(u, v)) : path.line(to: p(u, v))
        }
        path.close(); path.lineWidth = s * 0.05; path.fill(); path.stroke()
    case .drop:
        path.move(to: p(0.5, 0.0))
        path.curve(to: p(0.86, 0.64), controlPoint1: p(0.62, 0.24), controlPoint2: p(0.86, 0.42))
        path.curve(to: p(0.14, 0.64), controlPoint1: p(0.86, 1.12), controlPoint2: p(0.14, 1.12))
        path.curve(to: p(0.5, 0.0), controlPoint1: p(0.14, 0.42), controlPoint2: p(0.38, 0.24))
        path.fill()
    case .play:
        path.move(to: p(0.22, 0.08)); path.line(to: p(0.9, 0.5)); path.line(to: p(0.22, 0.92)); path.close()
        path.lineWidth = s * 0.12; path.fill(); path.stroke()
    case .dots:
        for row in 0..<3 { for col in 0..<3 {
            NSBezierPath(ovalIn: NSRect(x: x + (0.04 + Double(col) * 0.35) * s, y: y + (0.04 + Double(row) * 0.35) * s,
                                        width: s * 0.22, height: s * 0.22)).fill()
        } }
    case .bubble:
        let body = NSRect(x: x, y: y + 0.22 * s, width: s, height: s * 0.72)
        path.append(NSBezierPath(roundedRect: body, xRadius: s * 0.3, yRadius: s * 0.3))
        path.move(to: p(0.2, 0.7)); path.line(to: p(0.1, 1.0)); path.line(to: p(0.46, 0.76)); path.close()
        path.fill()
    case .star:
        for i in 0..<10 {
            let a = Double(i) * .pi / 5 - .pi / 2, r = i % 2 == 0 ? 0.5 : 0.22
            let q = p(0.5 + cos(a) * r, 0.54 + sin(a) * r)
            i == 0 ? path.move(to: q) : path.line(to: q)
        }
        path.close(); path.lineWidth = s * 0.06; path.fill(); path.stroke()
    case .crescent:
        path.appendOval(in: box.insetBy(dx: s * 0.04, dy: s * 0.04))
        path.appendOval(in: box.insetBy(dx: s * 0.1, dy: s * 0.1).offsetBy(dx: s * 0.26, dy: s * 0.18))
        path.windingRule = .evenOdd; path.fill()
    case .plus:
        NSBezierPath(roundedRect: NSRect(x: x + 0.36 * s, y: y, width: s * 0.28, height: s), xRadius: s * 0.1, yRadius: s * 0.1).fill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y + 0.36 * s, width: s, height: s * 0.28), xRadius: s * 0.1, yRadius: s * 0.1).fill()
    case .layers:
        for (i, v) in [0.0, 0.3].enumerated() {
            let layer = NSBezierPath()
            layer.move(to: p(0.5, v + 0.06)); layer.line(to: p(0.96, v + 0.32)); layer.line(to: p(0.5, v + 0.58)); layer.line(to: p(0.04, v + 0.32)); layer.close()
            color.withAlphaComponent(i == 0 ? 1 : 0.6).setFill(); layer.fill()
        }
    case .page:
        let sheet = NSBezierPath(roundedRect: box.insetBy(dx: s * 0.12, dy: s * 0.02), xRadius: s * 0.1, yRadius: s * 0.1)
        sheet.lineWidth = s * 0.09; sheet.stroke()
        for v in [0.3, 0.5, 0.7] { path.move(to: p(0.3, v)); path.line(to: p(v == 0.7 ? 0.54 : 0.7, v)) }
        path.lineWidth = s * 0.09; path.stroke()
    case .peaks:
        path.move(to: p(0.0, 0.9)); path.line(to: p(0.36, 0.22)); path.line(to: p(0.62, 0.72)); path.line(to: p(0.74, 0.5)); path.line(to: p(1.0, 0.9)); path.close()
        path.lineWidth = s * 0.06; path.lineJoinStyle = .round; path.fill(); path.stroke()
    }
}

/// Plates as Icon Composer renders them, full-bleed: the Dark style's charcoal or the
/// Default style's white.
func appIcon(_ glyph: Glyph, _ color: NSColor, white: Bool, in frame: NSRect) {
    let radius = frame.width * 0.225
    let plate = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
    (white ? NSGradient(starting: hex(0xE8E8EA), ending: hex(0xFFFFFF))!
           : NSGradient(starting: hex(0x141414), ending: hex(0x2A2A2A))!).draw(in: plate, angle: 90)
    let rim = NSBezierPath(roundedRect: frame.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
    rim.lineWidth = 0.5
    NSColor(white: white ? 0 : 1, alpha: white ? 0.08 : 0.10).setStroke(); rim.stroke()
    draw(glyph, in: frame.insetBy(dx: frame.width * 0.26, dy: frame.width * 0.26), color)
}

// MARK: The grid

enum Tile { case made(Glyph, UInt32), white(Glyph, UInt32), ours(String) }
// The dark tiles never repeat the white tiles' glyphs, so the three read as the odd ones out.
let grid: [[Tile]] = [
    [.made(.play, 0xFF9F0A), .made(.dots, 0xBF5AF2), .made(.drop, 0x0A84FF), .white(.waves, 0x0A84FF), .ours("lector"),
     .made(.bubble, 0x64D2FF), .made(.crescent, 0x5E5CE6), .made(.plus, 0xFF375F), .white(.bars, 0xFF9500), .made(.peaks, 0x30D158)],
    [.made(.star, 0xFFD60A), .ours("spyglass"), .made(.page, 0x40C8E0), .made(.bolt, 0xFF453A), .made(.layers, 0xFF9F0A),
     .white(.ring, 0x34C759), .made(.drop, 0xBF5AF2), .ours("viaduct"), .made(.peaks, 0x64D2FF), .made(.plus, 0x5E5CE6)],
]
let size = 40.0, gap = 18.0
let gridX = (W - (Double(grid[0].count) * size + Double(grid[0].count - 1) * gap)) / 2
for (row, tiles) in grid.enumerated() {
    // The dark tiles sit back so the white ones carry the eye; the lower row a little further.
    let dim = row == 0 ? 0.62 : 0.5
    for (col, tile) in tiles.enumerated() {
        let frame = rect(x: gridX + Double(col) * (size + gap), top: 104 + Double(row) * (size + gap), width: size, height: size)
        switch tile {
        case .white(let glyph, let color):
            NSGraphicsContext.saveGraphicsState()
            let glare = NSShadow(); glare.shadowBlurRadius = 22; glare.shadowColor = NSColor(white: 1, alpha: 0.45); glare.set()
            appIcon(glyph, hex(color), white: true, in: frame)
            NSGraphicsContext.restoreGraphicsState()
            appIcon(glyph, hex(color), white: true, in: frame)
        case .made(let glyph, let color):
            NSGraphicsContext.current!.saveGraphicsState()
            NSGraphicsContext.current!.cgContext.setAlpha(dim)
            appIcon(glyph, hex(color), white: false, in: frame)
            NSGraphicsContext.current!.restoreGraphicsState()
        case .ours(let name):
            let image = NSImage(contentsOf: here.appendingPathComponent("tiles/\(name).png"))!
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: dim)
        }
    }
}

// MARK: The drag

// Finder puts the 112 pt icons' centres at (180, 300) and (460, 300).
let arrowY = H - 300
let shaft = NSBezierPath()
shaft.move(to: NSPoint(x: 262, y: arrowY))
shaft.line(to: NSPoint(x: 360, y: arrowY))
shaft.lineWidth = 9
shaft.lineCapStyle = .round
wool.setStroke()
shaft.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 380, y: arrowY))
head.line(to: NSPoint(x: 358, y: arrowY + 13))
head.line(to: NSPoint(x: 358, y: arrowY - 13))
head.close()
head.lineWidth = 7
head.lineJoinStyle = .round
wool.setFill()
head.fill()
head.stroke()

// Plates under the names Finder writes below each icon, 13 pt black. Measured on a mounted
// disk: the text runs from 369.6 to 379.3 pt. Wide enough for "Lampblack.app", which
// Finder shows when "Show all filename extensions" is on.
wool.withAlphaComponent(0.94).setFill()
for centre in [180.0, 460.0] {
    NSBezierPath(roundedRect: rect(x: centre - 55, top: 364, width: 110, height: 21), xRadius: 6, yRadius: 6).fill()
}

NSGraphicsContext.current = nil

// Faint grain, so the dark gradient doesn't band on real displays.
var generator = SystemRandomNumberGenerator()
let pixels = rep.bitmapData!
for offset in stride(from: 0, to: rep.bytesPerRow * rep.pixelsHigh, by: 4) {
    let noise = Int.random(in: -2...2, using: &generator)
    for channel in 0..<3 {
        pixels[offset + channel] = UInt8(clamping: Int(pixels[offset + channel]) + noise)
    }
}

try! rep.representation(using: .png, properties: [:])!.write(to: output)
