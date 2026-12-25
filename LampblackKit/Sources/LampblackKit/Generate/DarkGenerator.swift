import CoreGraphics
import Foundation
import simd

/// A generated dark icon at every icns size.
public struct DarkIcon: @unchecked Sendable {
    let images: [Int: CGImage]
    /// Why this icon shouldn't be applied without the user looking at it first.
    public let needsReview: String?
    /// The icon is a free-standing shape, so the whole of it went on the dark plate, which may not
    /// be what its maker meant.
    static let noPlate = "No background found: the whole icon was put on the dark plate"
    static let picture = "The icon is a picture, so it was darkened as a whole"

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
    /// A logo covering less of the plate than this is probably a misread.
    static let minCoverage = 0.004
    /// Below this luminance a light icon's background is dark already.
    static let darkBackground: Float = 0.035
    /// Mean brightness a picture is taken down to, and the furthest it is taken down.
    static let pictureBrightness: Float = 0.3
    static let minDim: Float = 0.5
    /// A picture with at least this share of flat colour is drawn artwork, not a photo.
    static let flatArtwork: Float = 0.6
    /// ...and with this much white it is drawn on white, rather than in white on a colour.
    static let whiteArtwork: Float = 0.3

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
        let problem: String? = switch logo.kind {
        case .freeStanding: DarkIcon.noPlate
        case .picture: DarkIcon.picture
        case .logo: coverage(logo.layer, mask: mask) < Self.minCoverage ? "No logo found on the icon" : nil
        }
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

    /// The logo lifted off `light`, coloured for the plate. A picture is darkened whole instead.
    static func logo(light: CGImage, plateMask: Bitmap) throws -> ExtractedLogo {
        var logo = try LogoExtractor.extract(light: light, plateMask: plateMask)
        let plateLuminance = ContrastFixer.luminance(plateMask.rgb(plateMask.width / 2, plateMask.height / 2))
        if logo.kind == .picture {
            if plateLuminance < 0.1 { darken(&logo.layer) }
            return logo
        }
        if let background = logo.background {
            LogoTinter.tint(&logo.layer, background: background, plateMask: plateMask, plateLuminance: plateLuminance)
        }
        // On a background as dark as the plate the logo already looks the way its maker meant.
        if let background = logo.background, background.luminance < darkBackground { return logo }
        ContrastFixer.fix(&logo.layer, plateLuminance: plateLuminance)
        return logo
    }

    /// Makes a picture about as dark as its neighbours in a dark Dock. Flat artwork on
    /// white gets a dark mode of its own: its whites and greys trade places with its blacks, and its colours stay.
    /// That would turn a photo into a negative, so a photo only has its light turned down. A picture
    /// that is dark already stays as it is.
    static func darken(_ picture: inout Bitmap) {
        let before = brightness(picture)
        guard before > pictureBrightness else { return }
        let look = look(picture)
        if look.flat > flatArtwork, look.white > whiteArtwork {
            for i in stride(from: 0, to: picture.data.count, by: 4) where picture.data[i + 3] > 0 {
                let c = SIMD3(picture.data[i], picture.data[i + 1], picture.data[i + 2])
                let neutral = 1 - smoothstep(0.1, 0.35, c.max() - c.min())
                let out = c + (ContrastFixer.flipped(c) - c) * neutral
                for k in 0..<3 { picture.data[i + k] = out[k] }
            }
        }
        let scale = min(1, max(minDim, pictureBrightness / max(brightness(picture), 1e-3)))
        for i in stride(from: 0, to: picture.data.count, by: 4) {
            for c in 0..<3 { picture.data[i + c] *= scale }
        }
    }

    private static func brightness(_ picture: Bitmap) -> Float {
        var sum: Float = 0, count: Float = 0
        for i in stride(from: 0, to: picture.data.count, by: 64) where picture.data[i + 3] > 0.5 {
            sum += picture.data[i] * 0.2126 + picture.data[i + 1] * 0.7152 + picture.data[i + 2] * 0.0722
            count += 1
        }
        return count > 0 ? sum / count : 0
    }

    /// Shares of the picture where the colour barely changes from one spot to the next, and where it
    /// is white or light grey.
    private static func look(_ picture: Bitmap) -> (flat: Float, white: Float) {
        let step = 8
        var flat: Float = 0, white: Float = 0, count: Float = 0
        for y in stride(from: 0, to: picture.height - step, by: step) {
            for x in stride(from: 0, to: picture.width - step, by: step)
            where picture.alpha(x, y) > 0.9 && picture.alpha(x + step, y) > 0.9 && picture.alpha(x, y + step) > 0.9 {
                let c = picture.rgb(x, y)
                count += 1
                if max(abs(picture.rgb(x + step, y) - c).max(), abs(picture.rgb(x, y + step) - c).max()) < 0.02 { flat += 1 }
                if c.min() > 0.75, c.max() - c.min() < 0.15 { white += 1 }
            }
        }
        return count > 0 ? (flat / count, white / count) : (0, 0)
    }

    private func coverage(_ logo: Bitmap, mask: Bitmap) -> Double {
        var inside = 0.0, covered = 0.0
        for y in stride(from: 0, to: logo.height, by: 4) {
            for x in stride(from: 0, to: logo.width, by: 4) where mask.alpha(x, y) > 0.5 {
                inside += 1
                covered += Double(logo.alpha(x, y))
            }
        }
        return inside > 0 ? covered / inside : 0
    }
}
