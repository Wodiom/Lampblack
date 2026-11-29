import AppKit
import CoreGraphics

enum Dominant: Equatable { case red, green, blue, other }

enum TestImages {
    static func solid(red: CGFloat, green: CGFloat, blue: CGFloat, size: Int = 1024, insetFraction: CGFloat = 0.1) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        let inset = CGFloat(size) * insetFraction
        ctx.addPath(CGPath(roundedRect: CGRect(x: inset, y: inset, width: CGFloat(size) - 2 * inset, height: CGFloat(size) - 2 * inset),
                           cornerWidth: CGFloat(size) / 5, cornerHeight: CGFloat(size) / 5, transform: nil))
        ctx.fillPath()
        return ctx.makeImage()!
    }

    static func centerColor(of image: CGImage) -> Dominant {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return .other }
        return dominant(c)
    }

    static func dominant(_ c: NSColor) -> Dominant {
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        if r > 0.6, g < 0.4, b < 0.4 { return .red }
        if g > 0.6, r < 0.4, b < 0.4 { return .green }
        if b > 0.6, r < 0.4, g < 0.4 { return .blue }
        return .other
    }
}
