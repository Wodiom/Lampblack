import Foundation

/// Lightens a logo that would disappear on the dark plate.
///
/// Only acts when most of the logo is too dark: a black glyph has nothing else to read against,
/// but dark shading inside a lighter logo reads against the logo itself and is left alone.
enum ContrastFixer {
    /// WCAG contrast ratio a logo colour needs against the plate.
    static let minContrast: Float = 3
    /// Below this HSL saturation a colour counts as grey/black and is flipped to its light counterpart.
    static let greySaturation: Float = 0.15
    /// Share of the logo (by coverage) that has to be too dark before anything is changed.
    static let darkShareToFix: Float = 0.5

    static func fix(_ logo: inout Bitmap, plateLuminance: Float) {
        guard darkShare(logo, plateLuminance: plateLuminance) >= darkShareToFix else { return }
        for y in 0..<logo.height {
            for x in 0..<logo.width where logo.alpha(x, y) > 0 {
                let c = logo.rgb(x, y)
                if contrast(luminance(c), plateLuminance) >= minContrast { continue }
                logo.set(x, y, lighten(c, plateLuminance: plateLuminance), logo.alpha(x, y))
            }
        }
    }

    static func darkShare(_ logo: Bitmap, plateLuminance: Float) -> Float {
        var total: Float = 0, dark: Float = 0
        for y in stride(from: 0, to: logo.height, by: 2) {
            for x in stride(from: 0, to: logo.width, by: 2) {
                let a = logo.alpha(x, y)
                guard a > 0 else { continue }
                total += a
                if contrast(luminance(logo.rgb(x, y)), plateLuminance) < minContrast { dark += a }
            }
        }
        return total > 0 ? dark / total : 0
    }

    static func lighten(_ c: SIMD3<Float>, plateLuminance: Float) -> SIMD3<Float> {
        var (h, s, l) = hsl(c)
        if s < greySaturation {
            // Black and dark grey become their light mirror, so a black glyph turns near-white.
            l = max(1 - l, 0.85)
            return rgb(h, s, l)
        }
        while l < 1, contrast(luminance(rgb(h, s, l)), plateLuminance) < minContrast { l += 0.02 }
        return rgb(h, s, min(l, 1))
    }

    static func luminance(_ c: SIMD3<Float>) -> Float {
        func lin(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.x) + 0.7152 * lin(c.y) + 0.0722 * lin(c.z)
    }

    static func contrast(_ a: Float, _ b: Float) -> Float { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    static func hsl(_ c: SIMD3<Float>) -> (Float, Float, Float) {
        let mx = c.max(), mn = c.min(), l = (mx + mn) / 2
        guard mx > mn else { return (0, 0, l) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h: Float
        if mx == c.x { h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0) } else if mx == c.y { h = (c.z - c.x) / d + 2 } else { h = (c.x - c.y) / d + 4 }
        return (h / 6, s, l)
    }

    static func rgb(_ h: Float, _ s: Float, _ l: Float) -> SIMD3<Float> {
        guard s > 0 else { return SIMD3(repeating: l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func hue(_ t0: Float) -> Float {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        return SIMD3(hue(h + 1 / 3), hue(h), hue(h - 1 / 3))
    }
}
