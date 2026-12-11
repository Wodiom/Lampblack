import Foundation
import simd

/// Lightens a logo that would disappear on the dark plate.
///
/// Only acts when most of the logo is too dark: a black glyph has nothing else to read against,
/// but dark shading inside a lighter logo reads against the logo itself and is left alone.
/// Black and grey turn light; coloured parts are all raised by the same amount, so they keep
/// their hue and their shading instead of flattening into one tone.
enum ContrastFixer {
    /// WCAG contrast ratio a logo colour needs against the plate.
    static let minContrast: Float = 3
    /// A colour counts as grey/black, and is flipped to its light counterpart, only when both
    /// its HSL saturation and the spread between its channels are below these. HSL saturation
    /// alone runs low for dull mid-tones, so a dull brown outline would be taken for grey;
    /// spread alone runs low for any very dark colour, so a near-black purple would.
    static let greySaturation: Float = 0.15
    static let greyChroma: Float = 0.08
    /// Share of the logo (by coverage) that has to be too dark before anything is changed.
    static let darkShareToFix: Float = 0.8
    /// A logo with at least this share of coloured pixels (by coverage) has coloured parts its
    /// black ones sit beside.
    static let colouredShareToMatch: Float = 0.25
    /// The lightest black flips to when it sits beside coloured parts: white would outshine them.
    static let greyBesideColour: Float = 0.72

    static func fix(_ logo: inout Bitmap, plateLuminance: Float) {
        guard darkShare(logo, plateLuminance: plateLuminance) >= darkShareToFix else { return }
        let (lift, colouredShare) = colourLift(logo, plateLuminance: plateLuminance)
        let greyCeiling: Float = colouredShare >= colouredShareToMatch ? greyBesideColour : 1
        // Beside coloured parts every grey darker than the flipped tone joins it, so a lighter
        // rim drawn on a black part doesn't turn into a dark line inside it.
        let keepGreyFrom: Float = greyCeiling < 1 ? greyCeiling : 0
        for y in 0..<logo.height {
            for x in 0..<logo.width where logo.alpha(x, y) > 0 {
                let c = logo.rgb(x, y)
                if isGrey(c) {
                    if contrast(luminance(c), plateLuminance) >= minContrast, hsl(c).2 >= keepGreyFrom { continue }
                    logo.set(x, y, lighten(c, plateLuminance: plateLuminance, greyCeiling: greyCeiling), logo.alpha(x, y))
                } else if lift > 0 {
                    logo.set(x, y, raised(c, by: lift), logo.alpha(x, y))
                }
            }
        }
    }

    /// How far every coloured pixel is raised: enough for the lighter quarter of the coloured
    /// parts (by coverage) to read on the plate. A flat colour is raised until all of it reads;
    /// a shaded one stays close to how it was drawn, its darker tones reading against the
    /// lighter ones around them. Also returns the coloured parts' share of the logo.
    static func colourLift(_ logo: Bitmap, plateLuminance: Float) -> (lift: Float, share: Float) {
        var needed: [(lift: Float, weight: Float)] = []
        var total: Float = 0
        for y in stride(from: 0, to: logo.height, by: 2) {
            for x in stride(from: 0, to: logo.width, by: 2) {
                let a = logo.alpha(x, y), c = logo.rgb(x, y)
                guard a > 0 else { continue }
                total += a
                guard !isGrey(c) else { continue }
                needed.append((liftToRead(c, plateLuminance: plateLuminance), a))
            }
        }
        needed.sort { $0.lift < $1.lift }
        let coloured = needed.reduce(0) { $0 + $1.weight }
        let share = total > 0 ? coloured / total : 0
        var sum: Float = 0
        for n in needed {
            sum += n.weight
            if sum >= coloured / 4 { return (n.lift, share) }
        }
        return (0, share)
    }

    /// The smallest amount added to every channel that makes `c` read on the plate.
    static func liftToRead(_ c: SIMD3<Float>, plateLuminance: Float) -> Float {
        func reads(_ d: Float) -> Bool { contrast(luminance(raised(c, by: d)), plateLuminance) >= minContrast }
        if reads(0) { return 0 }
        var low: Float = 0, high: Float = 1
        for _ in 0..<12 {
            let mid = (low + high) / 2
            if reads(mid) { high = mid } else { low = mid }
        }
        return high
    }

    /// The same amount added to every channel: lighter, with the colour's hue and its spread
    /// between channels unchanged.
    static func raised(_ c: SIMD3<Float>, by d: Float) -> SIMD3<Float> {
        simd_min(c + d, SIMD3(repeating: 1))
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

    static func isGrey(_ c: SIMD3<Float>) -> Bool { c.max() - c.min() < greyChroma && hsl(c).1 < greySaturation }

    static func lighten(_ c: SIMD3<Float>, plateLuminance: Float, greyCeiling: Float = 1) -> SIMD3<Float> {
        var (h, s, l) = hsl(c)
        if isGrey(c) {
            // Black and dark grey become their light mirror, so a black glyph turns near-white.
            l = min(max(1 - l, 0.85), greyCeiling)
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
