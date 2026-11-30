import CoreGraphics
import simd

/// Gives a white logo the colours of the coloured background it was drawn on.
///
/// On the dark plate a white logo would lose the app's colour entirely, so it takes the
/// background instead, as macOS does with its own icons (Mail, Messages). The background's
/// gradient is stretched over the logo, so a two-colour plate shows both colours in the logo.
/// Grey shading inside the logo becomes the same colour, darker; coloured details keep their colour.
enum LogoTinter {
    /// Logo pixels with less chroma (max - min channel) than this are grey or white, and take the
    /// background colour. Chroma rather than HSL saturation, which jumps to 1 for any off-white.
    static let greyChroma: Float = 0.15
    /// A grey pixel counts as white from this lightness up.
    static let whiteLightness: Float = 0.75
    /// How far a pixel may stray from the line between the background and white and still count as
    /// white washed with the background: the logo's anti-aliased rim, or a pale gradient (Discord).
    static let washResidual: Float = 0.08
    /// Share of the logo (by coverage) that has to be white before it is tinted.
    static let whiteShareToTint: Float = 0.8
    /// Backgrounds with less colour than this (white, grey, black) leave the logo white.
    static let minBackgroundSaturation: Float = 0.3
    /// Very dark backgrounds already look like the dark plate; very pale ones have too little colour.
    static let backgroundLightness: ClosedRange<Float> = 0.2...0.9
    /// The background is read this far in from the plate's box, where `GradientModel` was fitted.
    static let backgroundInset: CGFloat = 0.06

    static func tint(_ logo: inout Bitmap, background: GradientModel, plateMask: Bitmap, plateLuminance: Float) {
        guard let plateBox = plateMask.opaqueBounds(), let logoBox = logo.opaqueBounds() else { return }
        let source = plateBox.insetBy(dx: plateBox.width * backgroundInset, dy: plateBox.height * backgroundInset)
        guard isColoured(background, in: source), let brightest = whiteLevel(logo, background: background) else { return }

        for y in 0..<logo.height {
            for x in 0..<logo.width where logo.alpha(x, y) > 0 {
                guard let tone = tone(logo.rgb(x, y), on: background.color(x, y)) else { continue }
                let u = (CGFloat(x) - logoBox.minX) / logoBox.width, v = (CGFloat(y) - logoBox.minY) / logoBox.height
                let sx = source.minX + min(max(u, 0), 1) * source.width, sy = source.minY + min(max(v, 0), 1) * source.height
                let colour = readable(simd_clamp(background.color(Int(sx), Int(sy)), .zero, .one), plateLuminance: plateLuminance)
                let shade = tone.washed ? 1 : min(1, tone.lightness / brightest)
                logo.set(x, y, colour * shade, logo.alpha(x, y))
            }
        }
    }

    /// A logo pixel that takes the background colour: grey (with its lightness, kept as shading),
    /// or white washed with `background`, the background colour where the pixel sits. Nil for
    /// coloured details.
    static func tone(_ c: SIMD3<Float>, on background: SIMD3<Float>) -> (lightness: Float, washed: Bool)? {
        let lightness = (c.max() + c.min()) / 2
        if c.max() - c.min() < greyChroma { return (lightness, false) }
        let p = simd_clamp(background, .zero, .one), toWhite = SIMD3<Float>(repeating: 1) - p
        let t = simd_dot(c - p, toWhite) / max(simd_dot(toWhite, toWhite), 1e-6)
        guard t >= 0, abs(c - (p + toWhite * min(t, 1))).max() < washResidual else { return nil }
        return (lightness, true)
    }

    /// A grey pixel is white from `whiteLightness` up; a washed one always is.
    static func isWhite(_ tone: (lightness: Float, washed: Bool)) -> Bool {
        tone.washed || tone.lightness >= whiteLightness
    }

    /// Mostly one saturated, mid-light colour across the plate.
    static func isColoured(_ background: GradientModel, in box: CGRect) -> Bool {
        var saturation: Float = 0, lightness: Float = 0, count: Float = 0
        for i in 0...4 {
            for j in 0...4 {
                let x = Int(box.minX + box.width * CGFloat(i) / 4), y = Int(box.minY + box.height * CGFloat(j) / 4)
                let (_, s, l) = ContrastFixer.hsl(simd_clamp(background.color(x, y), .zero, .one))
                saturation += s; lightness += l; count += 1
            }
        }
        return saturation / count >= minBackgroundSaturation && backgroundLightness.contains(lightness / count)
    }

    /// The lightness of the logo's white, or nil when too little of the logo is white.
    static func whiteLevel(_ logo: Bitmap, background: GradientModel) -> Float? {
        var total: Float = 0, white: Float = 0, brightest: Float = 0
        for y in stride(from: 0, to: logo.height, by: 2) {
            for x in stride(from: 0, to: logo.width, by: 2) {
                let a = logo.alpha(x, y)
                guard a > 0 else { continue }
                total += a
                guard let tone = tone(logo.rgb(x, y), on: background.color(x, y)), isWhite(tone) else { continue }
                white += a
                if a > 0.5, !tone.washed { brightest = max(brightest, tone.lightness) }
            }
        }
        guard total > 0, white / total >= whiteShareToTint else { return nil }
        // A logo that is all pale gradient has no grey to measure; its white is white.
        return brightest > 0 ? brightest : 1
    }

    /// The colour, lightened if needed until it reads on the dark plate.
    static func readable(_ c: SIMD3<Float>, plateLuminance: Float) -> SIMD3<Float> {
        guard ContrastFixer.contrast(ContrastFixer.luminance(c), plateLuminance) < ContrastFixer.minContrast else { return c }
        return ContrastFixer.lighten(c, plateLuminance: plateLuminance)
    }
}
