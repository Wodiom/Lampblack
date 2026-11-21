import CoreGraphics
import Foundation
import simd

/// The logo lifted off a light icon, on a transparent 1024 canvas, already positioned
/// where it belongs on the system plate.
struct ExtractedLogo {
    var layer: Bitmap
    /// Set when the light icon's own plate couldn't be modelled cleanly.
    var problem: String?
    let hadPlate: Bool
    /// The light icon's own plate is already dark, so macOS shows it fine in Dark mode.
    var alreadyDark = false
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
    /// Plates darker than this (relative luminance) already suit Dark mode.
    static let alreadyDarkLuminance: Float = 0.06

    static func extract(light: CGImage, plateMask: Bitmap) throws -> ExtractedLogo {
        let icon = try Bitmap(light, pixels: size)
        guard let systemPlate = plateMask.opaqueBounds() else { throw GenerateError.emptyPlate }
        guard let iconBounds = icon.opaqueBounds() else {
            return ExtractedLogo(layer: Bitmap(width: size, height: size), problem: "The icon is empty", hadPlate: false)
        }

        let onPlate = place(icon, from: iconBounds, into: systemPlate)
        var problem: String?
        if followsIconGrid(iconBounds, systemPlate), hasPlateShape(onPlate, plateMask: plateMask) {
            let band = bandPixels(systemPlate, mask: plateMask)
            let model = GradientModel.fit(onPlate, at: band)
            if model.residual <= maxPlateResidual {
                if model.meanLuminance(onPlate) < alreadyDarkLuminance {
                    var logo = ExtractedLogo(layer: logo(from: onPlate, model: model, palette: nil, plateMask: plateMask),
                                             problem: nil, hadPlate: true)
                    logo.alreadyDark = true
                    return logo
                }
                let palette = PlatePalette(onPlate, at: model.inliers + cornerRimPixels(systemPlate, mask: plateMask))
                return ExtractedLogo(layer: logo(from: onPlate, model: model, palette: palette, plateMask: plateMask),
                                     problem: nil, hadPlate: true)
            }
            // A plate-shaped icon whose background isn't a plain colour or gradient: the whole
            // icon goes on the plate, which rarely looks designed.
            problem = "The icon background has a texture or picture"
        }
        let target = systemPlate.insetBy(dx: systemPlate.width * (1 - freeShapeScale) / 2,
                                         dy: systemPlate.height * (1 - freeShapeScale) / 2)
        return ExtractedLogo(layer: place(icon, from: iconBounds, into: fit(iconBounds.size, in: target)), problem: problem, hadPlate: false)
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

    private static func logo(from icon: Bitmap, model: GradientModel, palette: PlatePalette?, plateMask: Bitmap) -> Bitmap {
        var logo = Bitmap(width: size, height: size)
        let box = plateMask.opaqueBounds() ?? .zero
        for y in 0..<size {
            for x in 0..<size {
                let a = icon.alpha(x, y)
                guard a > 0 else { continue }
                let c = icon.rgb(x, y), plate = model.color(x, y)
                let diff = abs(c - plate).max()
                var t = smoothstep(edgeLow, edgeHigh, diff) * innerness(x, y, plateMask, box: box)
                // Multi-stop gradients drift from the model towards the plate's edges; there a
                // pixel in one of the plate's own colours is plate.
                if t > 0, isInOuterRing(x, y, box), palette?.contains(c) == true { t = 0 }
                guard t > 0 else { continue }
                // Undo the anti-aliasing blend with the plate to recover the logo's own colour.
                let pure = simd_clamp((c - plate * (1 - t)) / t, SIMD3(repeating: 0), SIMD3(repeating: 1))
                logo.set(x, y, pure, t * a)
            }
        }
        return logo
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

    /// Outside the middle 60 % of the plate.
    static func isInOuterRing(_ x: Int, _ y: Int, _ box: CGRect) -> Bool {
        !box.insetBy(dx: box.width * 0.2, dy: box.height * 0.2).contains(CGPoint(x: x, y: y))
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

/// colour = quadratic in x and y per channel, least squares over sample points. Quadratic so
/// multi-stop and radial-looking plates (Canva, Tor Browser) fit as well as flat ones.
struct GradientModel {
    static let terms = 6
    /// Per channel coefficients for [1, u, v, u², uv, v²], with u and v scaled to 0...1.
    var coefficients = [[Double]](repeating: [Double](repeating: 0, count: terms), count: 3)
    var residual: Float = 0
    /// The sample points that fit the plate (the logo's samples dropped).
    var inliers: [(Int, Int)] = []

    /// Average relative luminance of the plate at its inlier samples.
    func meanLuminance(_ icon: Bitmap) -> Float {
        guard !inliers.isEmpty else { return 1 }
        return inliers.reduce(0) { $0 + ContrastFixer.luminance(icon.rgb($1.0, $1.1)) } / Float(inliers.count)
    }

    static func basis(_ x: Int, _ y: Int) -> [Double] {
        let u = Double(x) / Double(LogoExtractor.size), v = Double(y) / Double(LogoExtractor.size)
        return [1, u, v, u * u, u * v, v * v]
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
        model.inliers = kept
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

/// The colours found along the plate's rim, on a coarse RGB grid, grown by one cell.
struct PlatePalette {
    static let levels = 32
    private var cells = [Bool](repeating: false, count: levels * levels * levels)

    init(_ icon: Bitmap, at points: [(Int, Int)]) {
        var seen = [Bool](repeating: false, count: cells.count)
        for (x, y) in points { seen[Self.cell(icon.rgb(x, y))] = true }
        let n = Self.levels
        for i in 0..<seen.count where seen[i] {
            let r = i / (n * n), g = i / n % n, b = i % n
            for dr in -1...1 { for dg in -1...1 { for db in -1...1 {
                let rr = r + dr, gg = g + dg, bb = b + db
                guard (0..<n).contains(rr), (0..<n).contains(gg), (0..<n).contains(bb) else { continue }
                cells[(rr * n + gg) * n + bb] = true
            } } }
        }
    }

    func contains(_ c: SIMD3<Float>) -> Bool { cells[Self.cell(c)] }

    private static func cell(_ c: SIMD3<Float>) -> Int {
        func q(_ v: Float) -> Int { min(levels - 1, max(0, Int(v * Float(levels)))) }
        return (q(c.x) * levels + q(c.y)) * levels + q(c.z)
    }
}
