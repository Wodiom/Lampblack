import CoreGraphics
import Foundation

/// A generated dark icon at every icns size.
public struct DarkIcon: @unchecked Sendable {
    let images: [Int: CGImage]
    /// Why this icon shouldn't be applied without the user looking at it first.
    public let needsReview: String?
    /// The icon showed no plate of its own (a free-standing shape, or art filling the whole tile),
    /// so the whole of it went on the dark plate, which may not be what its maker meant.
    static let noPlate = "No background found: the whole icon was put on the dark plate"

    public func image(pixels: Int) -> CGImage? { images[pixels] }

    /// The icns Lampblack applies: `light` (the icon the app shows today) with this icon as its dark set.
    public func icns(light: CGImage) throws -> Data {
        try IcnsBuilder.build(light: { _ in light }, dark: { pixels in
            guard let image = images[pixels] else { throw PlateCaptureError.renderFailed(pixels) }
            return image
        })
    }
}

/// Puts a light icon's logo on the system's own dark plate.
public struct DarkGenerator: Sendable {
    let plate: Plate
    /// Logos covering less or more of the plate than this are probably a misread.
    static let coverageRange: ClosedRange<Double> = 0.004...0.85

    public init(plate: Plate) { self.plate = plate }

    public func generate(light: CGImage) throws -> DarkIcon {
        guard let plate1024 = plate.image(pixels: LogoExtractor.size) else { throw PlateCaptureError.renderFailed(LogoExtractor.size) }
        let mask = try Bitmap(plate1024)
        let logo = try Self.logo(light: light, plateMask: mask)
        let layer = try logo.layer.cgImage()

        var images: [Int: CGImage] = [:]
        for pixels in plate.sizes {
            guard let plateImage = plate.image(pixels: pixels) else { continue }
            images[pixels] = try composite(layer, on: plateImage, pixels: pixels)
        }
        let problem = logo.problem ?? (logo.hadPlate ? coverageProblem(logo.layer, mask: mask) : DarkIcon.noPlate)
        return DarkIcon(images: images, needsReview: problem)
    }

    /// Whether `image` is a finished icon with a plate of its own, so it can go on as it is. Anything
    /// else, such as a bare logo, is meant to be set on the dark plate.
    public func isFinishedIcon(_ image: CGImage) -> Bool {
        guard let plate1024 = plate.image(pixels: LogoExtractor.size), let mask = try? Bitmap(plate1024),
              let icon = try? Bitmap(image, pixels: LogoExtractor.size) else { return false }
        return LogoExtractor.onPlate(icon, plateMask: mask) != nil
    }

    private func composite(_ layer: CGImage, on plateImage: CGImage, pixels: Int) throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw GenerateError.composite }
        let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        ctx.interpolationQuality = .high
        ctx.draw(plateImage, in: rect)
        // Soft shadow under the logo, close to Icon Composer's default.
        let p = CGFloat(pixels)
        ctx.setShadow(offset: CGSize(width: 0, height: -p * 0.006), blur: p * 0.02,
                      color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.draw(layer, in: rect)
        guard let out = ctx.makeImage() else { throw GenerateError.composite }
        return out
    }

    /// The logo lifted off `light`, coloured for the dark plate. Free-standing shapes keep their
    /// own outline and shading, as macOS shows them today.
    static func logo(light: CGImage, plateMask: Bitmap) throws -> ExtractedLogo {
        var logo = try LogoExtractor.extract(light: light, plateMask: plateMask)
        guard let background = logo.background else { return logo }
        let plateLuminance = ContrastFixer.luminance(plateMask.rgb(plateMask.width / 2, plateMask.height / 2))
        LogoTinter.tint(&logo.layer, background: background, plateMask: plateMask, plateLuminance: plateLuminance)
        ContrastFixer.fix(&logo.layer, plateLuminance: plateLuminance)
        return logo
    }

    private func coverageProblem(_ logo: Bitmap, mask: Bitmap) -> String? {
        var inside = 0.0, covered = 0.0
        for y in stride(from: 0, to: logo.height, by: 4) {
            for x in stride(from: 0, to: logo.width, by: 4) where mask.alpha(x, y) > 0.5 {
                inside += 1
                covered += Double(logo.alpha(x, y))
            }
        }
        let share = inside > 0 ? covered / inside : 0
        if share < Self.coverageRange.lowerBound { return "No logo found on the icon" }
        if share > Self.coverageRange.upperBound { return "The logo fills almost the whole icon" }
        return nil
    }
}
