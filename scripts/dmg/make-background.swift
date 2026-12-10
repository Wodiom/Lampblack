// The DMG window's background: the poster's "Your whole Dock, dark." over a short Dock
// that holds only what Finder draws on it, Lampblack and the Applications link, with the
// drag arrow between them. No other icons, so nothing else looks like part of the install.
//
// Finder draws the icons' names in black on any background and in either appearance,
// so each name sits on a light pill shaped like Finder's own label highlight.
// Drawn at 2x and saved at 144 dpi, so Finder shows it at its size in points.
//
// Usage: swift scripts/dmg/make-background.swift <output.png>
// The type is Cabinet Grotesk from the website repo; set LAMPBLACK_FONTS to another
// folder holding cabinet-grotesk-{500,800}.woff2 if the repos aren't side by side.
// The geometry has to match the window and icon positions in scripts/make-dmg.sh.
import AppKit

let W = 640.0, H = 440.0
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-background.swift <output.png>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])

let fontDir = ProcessInfo.processInfo.environment["LAMPBLACK_FONTS"].map { URL(fileURLWithPath: $0) }
    ?? here.appendingPathComponent("../../../website/assets/fonts").standardizedFileURL
func cabinet(_ weight: Int, _ size: Double) -> NSFont {
    let url = fontDir.appendingPathComponent("cabinet-grotesk-\(weight).woff2")
    guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
          let descriptor = descriptors.first else {
        FileHandle.standardError.write("FAILED: no Cabinet Grotesk at \(url.path)\n".data(using: .utf8)!)
        exit(1)
    }
    return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
}

func hex(_ v: UInt32, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255, alpha: alpha)
}
// Lampblack's palette, from the posters: soot canvas, wool ink, soft wool for secondary text.
let wool = hex(0xEDE6D8)
let soft = hex(0xB4AA9B)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * 2), pixelsHigh: Int(H * 2),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.imageInterpolation = .high
let cg = NSGraphicsContext.current!.cgContext

/// Coordinates below are top-down, like Finder's icon positions; this flips them.
func rect(x: Double, top: Double, width: Double, height: Double) -> NSRect {
    NSRect(x: x, y: H - top - height, width: width, height: height)
}

// Canvas: soot, warming toward the bottom.
NSGradient(colors: [hex(0x0B0A08), hex(0x0B0A08), hex(0x15120F)], atLocations: [0, 0.6, 1], colorSpace: .sRGB)!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

// Wool light behind the Dock, as on the crest poster.
cg.saveGState()
cg.translateBy(x: W / 2, y: H - 300)
cg.scaleBy(x: 1, y: 0.62)
let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
    wool.withAlphaComponent(0.34).cgColor, wool.withAlphaComponent(0.14).cgColor, wool.withAlphaComponent(0).cgColor,
] as CFArray, locations: [0, 0.42, 1])!
cg.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: W * 0.56, options: [])
cg.restoreGState()

// Headline and subline.
func centred(_ string: String, _ font: NSFont, _ color: NSColor, kern: Double, top: Double) {
    let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .kern: kern])
    line.draw(at: NSPoint(x: (W - line.size().width) / 2, y: H - top - line.size().height))
}
centred("Your whole Dock, dark.", cabinet(800, 38), wool, kern: -1.3, top: 88)
centred("Dark icons for the apps that don’t ship one.", cabinet(500, 15), soft, kern: -0.15, top: 138)

// The Dock: glass shelf around both icons and their names. Finder's 112 pt icons are
// centred at (180, 300) and (460, 300) and stand taller than the shelf, like magnified tiles.
let dock = rect(x: 104, top: 280, width: 432, height: 116)
let shelf = NSBezierPath(roundedRect: dock, xRadius: 26, yRadius: 26)
hex(0x231F1C, 0.72).setFill()
shelf.fill()
shelf.lineWidth = 1
wool.withAlphaComponent(0.16).setStroke()
shelf.stroke()
let sheen = NSBezierPath()
sheen.move(to: NSPoint(x: dock.minX + 22, y: dock.maxY - 1.5))
sheen.line(to: NSPoint(x: dock.maxX - 22, y: dock.maxY - 1.5))
sheen.lineWidth = 1
wool.withAlphaComponent(0.06).setStroke()
sheen.stroke()

// The drag.
let arrowY = H - 300
let shaft = NSBezierPath()
shaft.move(to: NSPoint(x: 268, y: arrowY))
shaft.line(to: NSPoint(x: 356, y: arrowY))
shaft.lineWidth = 9
shaft.lineCapStyle = .round
wool.setStroke()
shaft.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 374, y: arrowY))
head.line(to: NSPoint(x: 354, y: arrowY + 12))
head.line(to: NSPoint(x: 354, y: arrowY - 12))
head.close()
head.lineWidth = 7
head.lineJoinStyle = .round
wool.setFill()
head.fill()
head.stroke()

// Pills under the names Finder writes below each icon, 13 pt black. Measured on a mounted
// disk: the text runs from 369.6 to 379.3 pt. Wide enough for "Lampblack.app", which
// Finder shows when "Show all filename extensions" is on.
wool.withAlphaComponent(0.94).setFill()
for centre in [180.0, 460.0] {
    NSBezierPath(roundedRect: rect(x: centre - 52, top: 365, width: 104, height: 19), xRadius: 9.5, yRadius: 9.5).fill()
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
