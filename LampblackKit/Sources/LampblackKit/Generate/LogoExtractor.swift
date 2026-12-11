import CoreGraphics
import Foundation
import simd

/// The logo lifted off a light icon, on a transparent 1024 canvas, already positioned
/// where it belongs on the system plate.
struct ExtractedLogo {
    var layer: Bitmap
    /// Set when the light icon's own plate couldn't be modelled cleanly.
    var problem: String?
    /// The light icon's own background, when the logo was lifted off one.
    let background: GradientModel?
    var hadPlate: Bool { background != nil }
}

/// Splits a light icon into plate and logo.
///
/// The icon is first scaled so its outline lands on the system plate. If it then has the
/// plate's shape (filled inside, see-through in the rounded corners) and its background fits a
/// smooth gradient, every pixel that differs from that gradient is logo. Anything else (a
/// free-standing shape, square art, a picture) is taken whole and set on the plate, as macOS
/// does with old icons.
enum LogoExtractor {
    static let size = 1024
    /// Differences below this are plate; above `edgeHigh` they are fully logo.
    static let edgeLow: Float = 0.06
    static let edgeHigh: Float = 0.16
    /// Backgrounds that stray further than this from a smooth gradient are textures or pictures.
    static let maxPlateResidual: Float = 0.04
    /// Free-standing shapes are fitted into this share of the plate.
    static let freeShapeScale: CGFloat = 0.8
    /// Logo pixels this close to the plate edge are faded out: they are leftovers of the light
    /// plate's rim, not logo.
    static let edgeFade = 18
    /// Grey shading on a grey or white plate: the plate colour scaled by this much. Kept narrow,
    /// since a mid-grey logo on white is the plate colour scaled too.
    static let achromaticShade: ClosedRange<Float> = 0.8...0.98
    /// Shading on a coloured plate: same hue, lightness this share of the plate's.
    static let chromaticShade: ClosedRange<Float> = 0.6...0.98

    static func extract(light: CGImage, plateMask: Bitmap) throws -> ExtractedLogo {
        let icon = try Bitmap(light, pixels: size)
        guard let systemPlate = plateMask.opaqueBounds() else { throw GenerateError.emptyPlate }
        guard let iconBounds = icon.opaqueBounds() else {
            return ExtractedLogo(layer: Bitmap(width: size, height: size), problem: "The icon is empty", background: nil)
        }

        var problem: String?
        if let onPlate = onPlate(icon, plateMask: plateMask) {
            let model = GradientModel.fit(onPlate, at: bandPixels(systemPlate, mask: plateMask) + cornerRimPixels(systemPlate, mask: plateMask))
            if model.residual <= maxPlateResidual {
                return ExtractedLogo(layer: logo(from: onPlate, model: model, plateMask: plateMask), problem: nil, background: model)
            }
            // A plate-shaped icon whose background isn't a plain colour or gradient: the whole
            // icon goes on the plate, which rarely looks designed.
            problem = "The icon background has a texture or picture"
        }
        let target = systemPlate.insetBy(dx: systemPlate.width * (1 - freeShapeScale) / 2,
                                         dy: systemPlate.height * (1 - freeShapeScale) / 2)
        return ExtractedLogo(layer: place(icon, from: iconBounds, into: fit(iconBounds.size, in: target)), problem: problem, background: nil)
    }

    /// `icon` scaled so its outline lands on the system plate, when it has the plate's shape.
    static func onPlate(_ icon: Bitmap, plateMask: Bitmap) -> Bitmap? {
        guard let systemPlate = plateMask.opaqueBounds(), let iconBounds = icon.opaqueBounds(),
              followsIconGrid(iconBounds, systemPlate) else { return nil }
        let placed = place(icon, from: iconBounds, into: systemPlate)
        return hasPlateShape(placed, plateMask: plateMask) ? placed : nil
    }

    /// Filled where the system plate is solid, and mostly see-through in the plate's rounded corners.
    static func hasPlateShape(_ icon: Bitmap, plateMask: Bitmap) -> Bool {
        guard let box = plateMask.opaqueBounds() else { return false }
        var inside = 0, filled = 0, corners = 0, cornersFilled = 0
        for y in stride(from: Int(box.minY), to: Int(box.maxY), by: 4) {
            for x in stride(from: Int(box.minX), to: Int(box.maxX), by: 4) {
                let m = plateMask.alpha(x, y)
                if m > 0.99 {
                    inside += 1
                    if icon.alpha(x, y) > 0.9 { filled += 1 }
                } else if m < 0.01 {
                    corners += 1
                    if icon.alpha(x, y) > 0.5 { cornersFilled += 1 }
                }
            }
        }
        guard inside > 0, Double(filled) / Double(inside) > 0.97 else { return false }
        return corners == 0 || Double(cornersFilled) / Double(corners) < 0.3
    }

    private static func logo(from icon: Bitmap, model: GradientModel, plateMask: Bitmap) -> Bitmap {
        let box = plateMask.opaqueBounds() ?? .zero
        // Difference from the plate, 0 where the pixel is plate shading.
        var difference = [Float](repeating: 0, count: size * size)
        var shade = [Bool](repeating: false, count: size * size)
        for y in 0..<size {
            for x in 0..<size where icon.alpha(x, y) > 0 {
                let c = icon.rgb(x, y), plate = model.color(x, y), i = y * size + x
                difference[i] = abs(c - plate).max()
                shade[i] = isShade(c, of: plate)
            }
        }
        // A shadow on the plate runs out onto the plate. A patch of plate-like shading closed in
        // by logo all round is part of the logo instead, such as a tan highlight on a bronze lamp
        // drawn on a cream plate, so only the patches that reach the plate are dropped.
        for i in shadowPixels(shade: shade, difference: difference, icon: icon) { difference[i] = 0 }
        // Dithered or noisy regions flip between plate and logo pixel by pixel; deciding on the
        // neighbourhood average keeps the logo's outline smooth.
        let smoothed = boxBlur(difference, radius: 2)
        // How much of each pixel is logo, 0...1.
        var share = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size where icon.alpha(x, y) > 0 {
                share[y * size + x] = smoothstep(edgeLow, edgeHigh, smoothed[y * size + x]) * innerness(x, y, plateMask, box: box)
            }
        }

        // Pixels within 3 px of solid logo: partial ones there are the logo's anti-aliased edge.
        let nearSolid = boxBlur(share.map { $0 >= 0.99 ? 1 : 0 }, radius: 3)
        // The smoothing also spreads the logo a few pixels onto plain plate, which would leave an
        // outline of the light plate's colour around it, and the core of a soft shadow hugging
        // the logo is too dark to count as shading. On the logo's outer boundary a pixel that is
        // a mix of the plate and the logo colour beside it is that logo colour, covering the
        // pixel by the share of the mix. Failing that, a faint or shadow-coloured pixel's
        // coverage is its difference from the plate against the strongest difference close by.
        let nearOutside = maxFilter(share.map { $0 > 0 ? 0 : 1 }, radius: edgeReach)
        let interior = share.indices.map { share[$0] >= 0.99 && nearOutside[$0] == 0 }
        let nearby = maxFilter(difference, radius: edgeReach)
        var logo = Bitmap(width: size, height: size)
        for y in 0..<size {
            for x in 0..<size {
                let i = y * size + x
                var t = share[i]
                guard t > 0 else { continue }
                var color = icon.rgb(x, y)
                var unblend = t < 0.99 && nearSolid[i] > 0
                if nearOutside[i] > 0 {
                    // These only take away coverage the smoothing added. Raising it would turn the
                    // faint edge of a soft glow or shadow, whose strongest difference close by is
                    // faint too, into an opaque line.
                    let plate = model.color(x, y)
                    if let edge = mix(color, plate: plate, around: x, y, in: icon, interior: interior) {
                        t = min(t, edge.share)
                        guard t > 0.02 else { continue }
                        logo.set(x, y, edge.logo, t * icon.alpha(x, y))
                        continue
                    }
                    if difference[i] < edgeHigh || isDarkerPlate(color, plate) {
                        t = nearby[i] > 0 ? min(t, difference[i] / nearby[i]) : 0
                        guard t > 0.02 else { continue }
                        unblend = true
                    }
                }
                if unblend {
                    // Undo the edge's blend with the light plate to recover the logo's own colour.
                    // Elsewhere a partial pixel is faint shading and keeps its colour as drawn.
                    let plate = model.color(x, y)
                    color = simd_clamp((color - plate * (1 - t)) / t, SIMD3(repeating: 0), SIMD3(repeating: 1))
                }
                logo.set(x, y, color, t * icon.alpha(x, y))
            }
        }
        return logo
    }

    /// How far from plain plate a pixel counts as the logo's outer boundary, and how far it
    /// looks for the logo colour it is mixed with.
    static let edgeReach = 3

    /// The logo colour within `edgeReach` px whose mix with `plate` gives `c`, and how much of
    /// that colour is in the mix. Nil when no colour close by explains `c` that way.
    static func mix(_ c: SIMD3<Float>, plate: SIMD3<Float>, around x: Int, _ y: Int, in icon: Bitmap,
                    interior: [Bool]) -> (logo: SIMD3<Float>, share: Float)? {
        var best: (residual: Float, logo: SIMD3<Float>, share: Float)?
        for sy in max(0, y - edgeReach)...min(size - 1, y + edgeReach) {
            for sx in max(0, x - edgeReach)...min(size - 1, x + edgeReach) where interior[sy * size + sx] {
                let logo = icon.rgb(sx, sy), toLogo = logo - plate, length = simd_dot(toLogo, toLogo)
                guard length > 0.01 else { continue }
                let share = simd_dot(c - plate, toLogo) / length
                guard share > 0, share < 1.05 else { continue }
                let residual = abs(c - (plate + toLogo * share)).max()
                if residual < (best?.residual ?? 0.04) { best = (residual, logo, min(share, 1)) }
            }
        }
        return best.map { ($0.logo, $0.share) }
    }

    /// The plate colour, only darker: what a shadow on the plate looks like, however deep.
    static func isDarkerPlate(_ c: SIMD3<Float>, _ plate: SIMD3<Float>) -> Bool {
        let scale = simd_dot(c, plate) / max(simd_dot(plate, plate), 1e-6)
        return (0.5..<1).contains(scale) && abs(c - plate * scale).max() < 0.04
    }

    /// Shading drawn on the light plate (a drop shadow, a long shadow): the plate colour made
    /// somewhat darker. It belongs to the light plate, not the logo; the dark icon gets its own
    /// shadow. A logo in the plate's hue is clearly darker than this, so it stays.
    static func isShade(_ c: SIMD3<Float>, of plate: SIMD3<Float>) -> Bool {
        let (plateHue, plateSaturation, plateLightness) = ContrastFixer.hsl(simd_clamp(plate, .zero, .one))
        guard plateLightness > 0.1 else { return false }
        if plateSaturation < 0.2 {
            // Grey or white plate: shading is the same grey, only a little darker.
            let scale = simd_dot(c, plate) / simd_dot(plate, plate)
            return (achromaticShade.lowerBound..<achromaticShade.upperBound).contains(scale) && abs(c - plate * scale).max() < 0.04
        }
        let (hue, saturation, lightness) = ContrastFixer.hsl(c)
        let hueGap = min(abs(hue - plateHue), 1 - abs(hue - plateHue))
        let ratio = lightness / plateLightness
        return hueGap < 0.04 && saturation >= plateSaturation * 0.8
            && (chromaticShade.lowerBound..<chromaticShade.upperBound).contains(ratio)
    }

    /// Every shade pixel in a patch (4-connected) that touches the plain plate: a pixel that
    /// isn't shade and hardly differs from the plate, or the icon's edge.
    private static func shadowPixels(shade: [Bool], difference: [Float], icon: Bitmap) -> [Int] {
        var seen = [Bool](repeating: false, count: size * size), out: [Int] = []
        for start in 0..<(size * size) where shade[start] && !seen[start] {
            var patch = [start], next = 0, reachesPlate = false
            seen[start] = true
            while next < patch.count {
                let i = patch[next], x = i % size, y = i / size
                next += 1
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                    guard nx >= 0, ny >= 0, nx < size, ny < size, icon.alpha(nx, ny) > 0 else { reachesPlate = true; continue }
                    let j = ny * size + nx
                    if shade[j] {
                        if !seen[j] { seen[j] = true; patch.append(j) }
                    } else if difference[j] < edgeLow {
                        reachesPlate = true
                    }
                }
            }
            if reachesPlate { out += patch }
        }
        return out
    }

    /// Mean over a (2r+1)² square, clamped at the canvas edges. Two passes (rows, columns).
    static func boxBlur(_ values: [Float], radius r: Int) -> [Float] {
        var rows = [Float](repeating: 0, count: values.count), out = rows
        for y in 0..<size {
            for x in 0..<size {
                var sum: Float = 0, n: Float = 0
                for k in max(0, x - r)...min(size - 1, x + r) { sum += values[y * size + k]; n += 1 }
                rows[y * size + x] = sum / n
            }
        }
        for y in 0..<size {
            for x in 0..<size {
                var sum: Float = 0, n: Float = 0
                for k in max(0, y - r)...min(size - 1, y + r) { sum += rows[k * size + x]; n += 1 }
                out[y * size + x] = sum / n
            }
        }
        return out
    }

    /// Largest value over a (2r+1)² square, clamped at the canvas edges. Two passes (rows, columns).
    static func maxFilter(_ values: [Float], radius r: Int) -> [Float] {
        var rows = [Float](repeating: 0, count: values.count), out = rows
        for y in 0..<size {
            for x in 0..<size {
                var m: Float = 0
                for k in max(0, x - r)...min(size - 1, x + r) { m = max(m, values[y * size + k]) }
                rows[y * size + x] = m
            }
        }
        for y in 0..<size {
            for x in 0..<size {
                var m: Float = 0
                for k in max(0, y - r)...min(size - 1, y + r) { m = max(m, rows[k * size + x]) }
                out[y * size + x] = m
            }
        }
        return out
    }

    /// 1 well inside the plate, falling to 0 within `edgeFade` px of its edge, and within twice
    /// that in the rounded corners, where light plates and the system plate curve differently.
    private static func innerness(_ x: Int, _ y: Int, _ mask: Bitmap, box: CGRect) -> Float {
        var reach = edgeFade
        if isInCorner(x, y, box) { reach *= 2 }
        let diagonal = reach * 7 / 10
        var lowest: Float = 1
        for (dx, dy) in [(reach, 0), (-reach, 0), (0, reach), (0, -reach),
                         (diagonal, diagonal), (-diagonal, diagonal), (diagonal, -diagonal), (-diagonal, -diagonal)] {
            let sx = x + dx, sy = y + dy
            let m: Float = (sx < 0 || sy < 0 || sx >= size || sy >= size) ? 0 : mask.alpha(sx, sy)
            lowest = min(lowest, m)
        }
        return lowest
    }

    static func isInCorner(_ x: Int, _ y: Int, _ box: CGRect) -> Bool {
        let nearX = min(CGFloat(x) - box.minX, box.maxX - CGFloat(x)), nearY = min(CGFloat(y) - box.minY, box.maxY - CGFloat(y))
        return nearX < box.width * 0.2 && nearY < box.height * 0.2
    }


    /// Pixels in the plate's corners within 30 px of its edge, where gradients end in colours
    /// the straight rim never reaches.
    static func cornerRimPixels(_ box: CGRect, mask: Bitmap) -> [(Int, Int)] {
        let reach = 30
        var out: [(Int, Int)] = []
        for y in stride(from: Int(box.minY), to: Int(box.maxY), by: 2) {
            for x in stride(from: Int(box.minX), to: Int(box.maxX), by: 2) where isInCorner(x, y, box) && mask.alpha(x, y) > 0.99 {
                let nearEdge = [(reach, 0), (-reach, 0), (0, reach), (0, -reach), (21, 21), (-21, 21), (21, -21), (-21, -21)].contains {
                    let sx = x + $0.0, sy = y + $0.1
                    return sx < 0 || sy < 0 || sx >= size || sy >= size || mask.alpha(sx, sy) < 0.5
                }
                if nearEdge { out.append((x, y)) }
            }
        }
        return out
    }

    /// Icons drawn on the macOS grid sit in the same box as the system plate (824 px on 1024,
    /// with a margin). Art that fills the canvas is a free-standing shape, whatever its outline.
    static func followsIconGrid(_ icon: CGRect, _ plate: CGRect) -> Bool {
        let tolerance = CGFloat(size) * 0.04
        return abs(icon.minX - plate.minX) <= tolerance && abs(icon.minY - plate.minY) <= tolerance
            && abs(icon.maxX - plate.maxX) <= tolerance && abs(icon.maxY - plate.maxY) <= tolerance
    }

    /// Pixels in a ring 3–8 % in from the plate's box, every 3 px, kept clear of the plate's edge.
    static func bandPixels(_ bounds: CGRect, mask: Bitmap) -> [(Int, Int)] {
        let outer = bounds.insetBy(dx: bounds.width * 0.03, dy: bounds.height * 0.03)
        let inner = bounds.insetBy(dx: bounds.width * 0.08, dy: bounds.height * 0.08)
        var out: [(Int, Int)] = []
        for y in stride(from: Int(outer.minY), to: Int(outer.maxY), by: 3) {
            for x in stride(from: Int(outer.minX), to: Int(outer.maxX), by: 3) {
                guard !inner.contains(CGPoint(x: x, y: y)), innerness(x, y, mask, box: bounds) > 0.99 else { continue }
                out.append((x, y))
            }
        }
        return out
    }

    static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        let scale = min(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    /// Redraws `source`'s `from` rectangle into `into` on a fresh transparent canvas.
    static func place(_ source: Bitmap, from: CGRect, into: CGRect) -> Bitmap {
        var out = Bitmap(width: size, height: size)
        let sx = from.width / into.width, sy = from.height / into.height
        for y in Int(into.minY.rounded(.down))..<min(size, Int(into.maxY.rounded(.up))) where y >= 0 {
            for x in Int(into.minX.rounded(.down))..<min(size, Int(into.maxX.rounded(.up))) where x >= 0 {
                let fx = from.minX + (CGFloat(x) + 0.5 - into.minX) * sx - 0.5
                let fy = from.minY + (CGFloat(y) + 0.5 - into.minY) * sy - 0.5
                let (c, a) = bilinear(source, fx, fy)
                if a > 0 { out.set(x, y, c, a) }
            }
        }
        return out
    }

    private static func bilinear(_ b: Bitmap, _ fx: CGFloat, _ fy: CGFloat) -> (SIMD3<Float>, Float) {
        let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let tx = Float(fx - CGFloat(x0)), ty = Float(fy - CGFloat(y0))
        var color = SIMD3<Float>(repeating: 0), alpha: Float = 0
        for (dx, dy, w) in [(0, 0, (1 - tx) * (1 - ty)), (1, 0, tx * (1 - ty)), (0, 1, (1 - tx) * ty), (1, 1, tx * ty)] {
            let x = x0 + dx, y = y0 + dy
            guard x >= 0, y >= 0, x < b.width, y < b.height else { continue }
            let a = b.alpha(x, y) * w
            color += b.rgb(x, y) * a
            alpha += a
        }
        return alpha > 0 ? (color / alpha, alpha) : (color, 0)
    }
}

/// colour = cubic in x and y per channel, least squares over sample points. Cubic so
/// multi-stop and radial-looking plates (Canva, Zoom, Tor Browser) are followed all the way
/// into the corners.
struct GradientModel {
    static let terms = 10
    /// Per channel coefficients for the cubic terms of u and v, both scaled to 0...1.
    var coefficients = [[Double]](repeating: [Double](repeating: 0, count: terms), count: 3)
    var residual: Float = 0

    static func basis(_ x: Int, _ y: Int) -> [Double] {
        let u = Double(x) / Double(LogoExtractor.size), v = Double(y) / Double(LogoExtractor.size)
        return [1, u, v, u * u, u * v, v * v, u * u * u, u * u * v, u * v * v, v * v * v]
    }

    func color(_ x: Int, _ y: Int) -> SIMD3<Float> {
        let b = Self.basis(x, y)
        var out = SIMD3<Float>(repeating: 0)
        for ch in 0..<3 { out[ch] = Float(zip(coefficients[ch], b).reduce(0) { $0 + $1.0 * $1.1 }) }
        return out
    }

    /// Fits the plate, then refits without the samples that are clearly logo (a bar or circle
    /// that runs into the band). `residual` is the mean error of the samples kept, or 1 when
    /// fewer than half could be kept.
    static func fit(_ icon: Bitmap, at points: [(Int, Int)]) -> GradientModel {
        var kept = points
        var model = leastSquares(icon, at: kept)
        for _ in 0..<2 where !kept.isEmpty {
            let errors = kept.map { abs(icon.rgb($0.0, $0.1) - model.color($0.0, $0.1)).max() }
            let median = errors.sorted()[errors.count / 2]
            let limit = max(0.03, 2 * median)
            kept = zip(kept, errors).filter { $0.1 <= limit }.map(\.0)
            model = leastSquares(icon, at: kept)
        }
        guard !points.isEmpty, kept.count * 2 >= points.count else { model.residual = 1; return model }
        model.residual = kept.reduce(0) { $0 + abs(icon.rgb($1.0, $1.1) - model.color($1.0, $1.1)).max() } / Float(kept.count)
        return model
    }

    private static func leastSquares(_ icon: Bitmap, at points: [(Int, Int)]) -> GradientModel {
        var normal = [[Double]](repeating: [Double](repeating: 0, count: terms), count: terms)
        var rhs = [[Double]](repeating: [Double](repeating: 0, count: terms), count: 3)
        for (x, y) in points {
            let b = basis(x, y), c = icon.rgb(x, y)
            for i in 0..<terms {
                for j in 0..<terms { normal[i][j] += b[i] * b[j] }
                for ch in 0..<3 { rhs[ch][i] += b[i] * Double(c[ch]) }
            }
        }
        var model = GradientModel()
        for ch in 0..<3 {
            if let s = solve(normal, rhs[ch]) { model.coefficients[ch] = s }
        }
        return model
    }

    /// Gaussian elimination with partial pivoting.
    private static func solve(_ a0: [[Double]], _ b0: [Double]) -> [Double]? {
        var a = a0, b = b0
        let n = b.count
        for col in 0..<n {
            guard let pivot = (col..<n).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }), abs(a[pivot][col]) > 1e-12 else { return nil }
            a.swapAt(col, pivot); b.swapAt(col, pivot)
            for row in col + 1..<n {
                let f = a[row][col] / a[col][col]
                for k in col..<n { a[row][k] -= f * a[col][k] }
                b[row] -= f * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            x[row] = (b[row] - (row + 1..<n).reduce(0) { $0 + a[row][$1] * x[$1] }) / a[row][row]
        }
        return x
    }
}

@inline(__always) func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}
