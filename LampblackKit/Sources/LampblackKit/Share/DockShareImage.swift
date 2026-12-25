import AppKit

/// Where everything sits in the Share Your Dock picture, in points from its top left corner.
public struct DockShareLayout: Equatable, Sendable {
    public static let size = CGSize(width: 1200, height: 900)
    /// Where the Before half ends and the After half starts.
    static let split: CGFloat = 400
    /// The middle of the Dock, from the top of its half.
    static let dockCenter: CGFloat = 234
    static let maxDock = CGSize(width: 1080, height: 284)
    static let maxTile: CGFloat = 150
    /// Icons stay in one row, like in a Dock, until they would get smaller than this.
    static let minSingleRowTile: CGFloat = 74
    private static let gap: CGFloat = 0.1, padding: CGFloat = 0.16

    public let tile: CGFloat
    /// The icons' frames in each half, in the order of the apps.
    public let before: [CGRect]
    public let after: [CGRect]
    let beforeDock: CGRect
    let afterDock: CGRect

    public init(count: Int) {
        var tile: CGFloat = 0, columns = 1, rows = 1
        for tryRows in 1...max(count, 1) {
            let tryColumns = max(1, (count + tryRows - 1) / tryRows)
            let fit = min(Self.maxTile, Self.maxDock.width / Self.units(tryColumns), Self.maxDock.height / Self.units(tryRows))
            if fit > tile { (tile, columns, rows) = (fit, tryColumns, (count + tryColumns - 1) / tryColumns) }
            if tryRows == 1, fit >= Self.minSingleRowTile { break }
        }
        self.tile = tile

        let size = CGSize(width: tile * Self.units(columns), height: tile * Self.units(max(rows, 1)))
        func dock(in top: CGFloat) -> CGRect {
            CGRect(x: (Self.size.width - size.width) / 2, y: top + Self.dockCenter - size.height / 2, width: size.width, height: size.height)
        }
        func tiles(in dock: CGRect) -> [CGRect] {
            let step = tile * (1 + Self.gap)
            return (0..<count).map { i in
                let row = i / columns
                // A short last row is centered.
                let inRow = min(columns, count - row * columns)
                let left = Self.size.width / 2 - (CGFloat(inRow) * step - tile * Self.gap) / 2
                return CGRect(x: left + CGFloat(i % columns) * step, y: dock.minY + tile * Self.padding + CGFloat(row) * step,
                              width: tile, height: tile)
            }
        }
        beforeDock = dock(in: 0)
        afterDock = dock(in: Self.split)
        before = tiles(in: beforeDock)
        after = tiles(in: afterDock)
    }

    /// The length of `n` tiles with the gaps between them and the Dock's padding, in tiles.
    private static func units(_ n: Int) -> CGFloat {
        CGFloat(n) + CGFloat(n - 1) * gap + 2 * padding
    }
}

/// Draws the Share Your Dock picture: the same apps in an unlit Dock before Lampblack, and in a glass
/// Dock with a glow behind it after.
public enum DockShareImage {
    static let scale: CGFloat = 2

    /// `badge` is Lampblack's own icon, for the bottom corner.
    public static func draw(_ apps: [DockShareApp], badge: CGImage?) -> CGImage? {
        let size = DockShareLayout.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        let layout = DockShareLayout(count: apps.count)
        drawBefore(apps, layout, in: context)
        drawAfter(apps, layout, in: context)

        text("Before", size: 38, weight: .medium, color: soft, in: context) { CGPoint(x: (size.width - $0) / 2, y: 70) }
        text("After", size: 38, weight: .bold, color: wool(1), in: context) { CGPoint(x: (size.width - $0) / 2, y: DockShareLayout.split + 70) }
        if let badge { context.draw(badge, in: flipped(CGRect(x: 56, y: 816, width: 50, height: 50))) }
        text("Lampblack", size: 25, weight: .semibold, color: wool(1), in: context) { _ in CGPoint(x: 116, y: 850) }
        text("wodiom.com/lampblack", size: 25, weight: .regular, color: soft, in: context) { CGPoint(x: size.width - 56 - $0, y: 850) }
        return context.makeImage()
    }

    // MARK: Halves

    private static func drawBefore(_ apps: [DockShareApp], _ layout: DockShareLayout, in context: CGContext) {
        context.setFillColor(color(0x1D1B19))
        context.fill(flipped(CGRect(x: 0, y: 0, width: DockShareLayout.size.width, height: DockShareLayout.split)))
        context.setFillColor(color(0x2B2826))
        context.addPath(shelf(layout.beforeDock, tile: layout.tile))
        context.fillPath()
        for (app, frame) in zip(apps, layout.before) { context.draw(app.before, in: flipped(frame)) }
    }

    private static func drawAfter(_ apps: [DockShareApp], _ layout: DockShareLayout, in context: CGContext) {
        let size = DockShareLayout.size
        let half = flipped(CGRect(x: 0, y: DockShareLayout.split, width: size.width, height: size.height - DockShareLayout.split))
        context.saveGState()
        context.clip(to: half)
        context.drawLinearGradient(gradient([(color(0x0B0A08), 0), (color(0x15120F), 1)]),
                                   start: CGPoint(x: 0, y: half.maxY), end: CGPoint(x: 0, y: half.minY), options: [])
        // The glow, an ellipse centered on the Dock.
        let dock = flipped(layout.afterDock)
        context.translateBy(x: dock.midX, y: dock.midY)
        context.scaleBy(x: 1, y: 290.0 / 696.0)
        context.drawRadialGradient(gradient([(wool(0.8), 0), (wool(0.3), 0.42), (wool(0), 1)]),
                                   startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 696, options: [])
        context.restoreGState()

        drawGlass(shelf(layout.afterDock, tile: layout.tile), over: half, in: context)
        for (app, frame) in zip(apps, layout.after) { drawLit(app.after, in: flipped(frame), context) }
    }

    /// See-through, so the glow behind it lights the Dock and the dark icons stand out on it.
    private static func drawGlass(_ glass: CGPath, over half: CGRect, in context: CGContext) {
        // Its shadow falls around it, not under the glass.
        context.saveGState()
        context.addRect(half)
        context.addPath(glass)
        context.clip(using: .evenOdd)
        context.setShadow(offset: CGSize(width: 0, height: -30 * scale), blur: 46 * scale, color: CGColor(gray: 0, alpha: 0.6))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(glass)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(glass)
        context.clip()
        context.setFillColor(wool(0.17))
        context.fill(half)
        // Half of the line is clipped away.
        context.setStrokeColor(wool(0.2))
        context.setLineWidth(2)
        context.addPath(glass)
        context.strokePath()
        // Light along the top edge: the sliver between the glass and itself moved down.
        var down = CGAffineTransform(translationX: 0, y: -2)
        context.setFillColor(wool(0.5))
        context.addPath(glass)
        if let lower = glass.copy(using: &down) { context.addPath(lower) }
        context.fillPath(using: .evenOdd)
        context.restoreGState()
    }

    /// The icon with its shadow and soft light on its top.
    private static func drawLit(_ icon: CGImage, in frame: CGRect, _ context: CGContext) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -5 * scale), blur: 6 * scale, color: CGColor(gray: 0, alpha: 0.47))
        context.beginTransparencyLayer(in: frame, auxiliaryInfo: nil)
        context.draw(icon, in: frame)
        // Only where the icon is.
        context.setBlendMode(.sourceAtop)
        context.drawLinearGradient(gradient([(wool(0.3), 0), (wool(0), 1)]), start: CGPoint(x: 0, y: frame.maxY),
                                   end: CGPoint(x: 0, y: frame.maxY - frame.height * 0.55), options: [])
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: Pieces

    private static let soft = color(0xB4AA9B)

    private static func wool(_ alpha: CGFloat) -> CGColor { color(0xEDE6D8, alpha) }

    private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    private static func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
    }

    private static func shelf(_ frame: CGRect, tile: CGFloat) -> CGPath {
        CGPath(roundedRect: flipped(frame), cornerWidth: tile * 0.36, cornerHeight: tile * 0.36, transform: nil)
    }

    /// Core Graphics counts from the bottom.
    private static func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: DockShareLayout.size.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// `baseline` gets the text's width and says where it starts.
    private static func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: CGColor, in context: CGContext,
                             baseline: (CGFloat) -> CGPoint) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
        let start = baseline(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textPosition = CGPoint(x: start.x, y: DockShareLayout.size.height - start.y)
        CTLineDraw(line, context)
    }
}
