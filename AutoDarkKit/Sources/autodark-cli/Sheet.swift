import AppKit
import AutoDarkKit
import Foundation

/// A review sheet: per app, its light icon, what macOS shows in Dark today, and AutoDark's dark icon.
enum Sheet {
    static let tile = 160
    static let pad = 24
    static let labelHeight = 44
    static let headerHeight = 56

    static func make(apps: [URL], output: URL) throws {
        let generator = DarkGenerator(plate: try PlateCapture.capture())
        let columns = ["Light", "macOS Dark today", "AutoDark Dark"]
        let rowHeight = tile + labelHeight + pad
        let width = pad + columns.count * (tile + pad) + 260
        let height = headerHeight + apps.count * rowHeight + pad

        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.restoreGraphicsState() }

        // Two backgrounds, like a Dock: light behind the light icon, dark behind the dark ones.
        NSColor(white: 0.93, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        let darkX = pad + tile + pad / 2
        NSColor(white: 0.16, alpha: 1).setFill()
        NSRect(x: darkX, y: 0, width: 2 * (tile + pad), height: height).fill()

        for (i, title) in columns.enumerated() {
            text(title, at: NSPoint(x: pad + i * (tile + pad), y: height - headerHeight + 18), size: 16, bold: true, dark: i > 0)
        }

        for (row, app) in apps.enumerated() {
            let top = height - headerHeight - row * rowHeight
            let y = top - tile
            let name = FileManager.default.displayName(atPath: app.path)
            do {
                let light = try AppIconSource.originalLightIcon(of: app)
                let dark = try generator.generate(light: light)
                draw(light, x: pad, y: y)
                draw(systemDark(app), x: pad + tile + pad, y: y)
                if let image = dark.image(pixels: 512) { draw(image, x: pad + 2 * (tile + pad), y: y) }
                note(name, dark.alreadyDark ? nil : dark.needsReview, top: top, alreadyDark: dark.alreadyDark)
            } catch {
                note(name, "Couldn't make an icon: \(error)", top: top)
            }
        }

        guard let png = rep.representation(using: .png, properties: [:]) else { throw GenerateError.imageEncode }
        try png.write(to: output)
    }

    private static func note(_ name: String, _ review: String?, top: Int, alreadyDark: Bool = false) {
        let x = pad + 3 * (tile + pad)
        text(name, at: NSPoint(x: x, y: top - 40), size: 15, bold: true, dark: false)
        let status = alreadyDark ? "Already dark: left alone" : review.map { "Needs a look: \($0)" } ?? "OK"
        let color: NSColor = alreadyDark ? .gray : review == nil ? .systemGreen : .systemOrange
        text(status, at: NSPoint(x: x, y: top - 64), size: 12, bold: false, dark: false, color: color, width: 250)
    }

    private static func draw(_ image: CGImage, x: Int, y: Int) {
        NSGraphicsContext.current?.cgContext.interpolationQuality = .high
        NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: x, y: y, width: tile, height: tile))
    }

    private static func systemDark(_ app: URL) -> CGImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        var out: CGImage!
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            var rect = CGRect(x: 0, y: 0, width: 512, height: 512)
            out = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        return out
    }

    private static func text(_ s: String, at p: NSPoint, size: CGFloat, bold: Bool, dark: Bool,
                             color: NSColor? = nil, width: CGFloat = 400) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
            .foregroundColor: color ?? (dark ? NSColor.white : NSColor.black),
        ]
        NSAttributedString(string: s, attributes: attrs).draw(in: NSRect(x: p.x, y: p.y - 30, width: width, height: 50))
    }
}
