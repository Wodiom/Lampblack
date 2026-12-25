import Foundation
import simd

/// Lightens the parts of a logo that would disappear on the dark plate.
///
/// Decided part by part: a black digit standing on the plate turns light even when the digit
/// beside it is blue, while black eyes in a yellow face stay black, since the face is what they
/// read against. Black and grey flip to their light counterpart, along with whatever is drawn
/// inside them; dark coloured parts are raised by one amount each, so they keep their hue and
/// shading.
enum ContrastFixer {
    /// WCAG contrast ratio a logo colour needs against the plate.
    static let minContrast: Float = 3
    /// ...and that dark coloured parts are raised to: colour reads as dimmer than grey.
    static let raisedContrast: Float = 4
    /// A part with less contrast than this needs help.
    static let darkContrast: Float = 2.2
    /// A colour counts as grey/black, and is flipped to its light counterpart, only when both
    /// its HSL saturation and the spread between its channels are below these. HSL saturation
    /// alone runs low for dull mid-tones, so a dull brown outline would be taken for grey;
    /// spread alone runs low for any very dark colour, so a near-black purple would.
    static let greySaturation: Float = 0.25
    static let greyChroma: Float = 0.08
    /// Share of a dark part's edge that has to face the plate, rather than the rest of the logo.
    /// The black outline of a coloured drawing faces the plate with little more than half.
    static let facingPlate: Float = 0.62
    /// A big solid dark part with something coloured on it (a red dot on a black disc) is a
    /// backdrop: the plate takes over that job and the part stays dark. It fills this much of its
    /// own box, this much of the grid, and what it holds is at least this large next to it.
    static let backdropSolidity: Float = 0.6
    static let backdropSize: Float = 0.05
    /// With only white or grey on it, it has to be a panel nearly as big as the plate; a smaller one
    /// (a black button with a white cross) or an oblong one (a clipboard) is the logo itself.
    static let panelSize: Float = 0.25
    /// Dark areas closer in colour than this are one dark shape to the eye.
    static let sameDark: Float = 0.15
    static let readableInside: Float = 0.04
    /// An area with this much edge for its size is only a line two or three cells wide.
    static let rimThinness: Float = 0.7
    /// Parts work on this grid.
    static let side = 256
    /// A logo with this little that reads on the plate is dark as a whole.
    static let wholeLogoDark: Float = 0.8

    static func hasDarkPanel(_ logo: Bitmap, plateLuminance: Float) -> Bool {
        let small = LogoExtractor.crop(logo, to: CGRect(x: 0, y: 0, width: logo.width, height: logo.height), pixels: side)
        return Parts(small, plateLuminance: plateLuminance).hasPanel
    }

    static func fix(_ logo: inout Bitmap, plateLuminance: Float) {
        // Only a dark plate swallows dark logos.
        guard plateLuminance < 0.1, let box = logo.opaqueBounds(threshold: 0.1) else { return }
        let small = LogoExtractor.crop(logo, to: CGRect(x: 0, y: 0, width: logo.width, height: logo.height), pixels: side)
        let parts = Parts(small, plateLuminance: plateLuminance)
        guard parts.kinds.contains(where: { $0 != .fine }) else { return }

        var flip = [Float](repeating: 0, count: side * side), lift = flip
        for i in parts.label.indices {
            let part = parts.label[i]
            guard part >= 0 else { continue }
            flip[i] = parts.kinds[part] == .flip ? 1 : 0
            lift[i] = parts.lifts[part]
        }
        // The change reaches the part's anti-aliased rim, which is too faint to belong to a part.
        let reachFlip = spread(flip, into: parts.label), reachLift = spread(lift, into: parts.label)
        let scale = Float(side) / Float(logo.width)
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) where logo.alpha(x, y) > 0 {
                let u = (Float(x) + 0.5) * scale - 0.5, v = (Float(y) + 0.5) * scale - 0.5
                let f = Grid.sample(reachFlip, side: side, u, v), l = Grid.sample(reachLift, side: side, u, v)
                guard f > 0 || l > 0 else { continue }
                let c = logo.rgb(x, y)
                let changed = isGrey(c) || l == 0 ? c + (flipped(c) - c) * smoothstep(0.2, 0.8, f) : raised(c, by: l)
                logo.set(x, y, changed, logo.alpha(x, y))
            }
        }
    }

    /// The logo cut into touching areas of one kind: dark grey, dark coloured, and the rest.
    struct Parts {
        enum Kind { case fine, flip, lift }
        /// The part each cell belongs to, -1 for the plate.
        var label: [Int]
        var kinds: [Kind] = []
        var lifts: [Float] = []
        /// A dark panel nearly as big as the plate carries the logo.
        var hasPanel = false

        init(_ logo: Bitmap, plateLuminance: Float) {
            let n = ContrastFixer.side
            label = [Int](repeating: -1, count: n * n)
            // 0 plate, 1 dark grey, 2 dark coloured, 3 light grey, 4 light coloured.
            let group: [UInt8] = (0..<n * n).map { i in
                guard logo.data[i * 4 + 3] > 0.4 else { return 0 }
                let c = logo.rgb(i % n, i / n), dark = contrast(luminance(c), plateLuminance) < darkContrast
                return isGrey(c) ? (dark ? 1 : 3) : (dark ? 2 : 4)
            }
            var groups: [UInt8] = [], areas: [Int] = [], boxes: [Int] = [], edges: [Int] = [], facing: [Float] = [], needs: [[Float]] = []
            var borders: [[Int: Int]] = [], touching: [(part: Int, cell: Int)] = [], squareness: [Float] = []
            for start in 0..<n * n where group[start] != 0 && label[start] < 0 {
                let id = groups.count, g = group[start]
                var stack = [start], area = 0, plate = 0, edge = 0, needed: [Float] = [], border: [Int: Int] = [:]
                var minX = n, maxX = 0, minY = n, maxY = 0
                label[start] = id
                while let i = stack.popLast() {
                    area += 1
                    if g == 2 { needed.append(liftToRead(logo.rgb(i % n, i / n), plateLuminance: plateLuminance)) }
                    let x = i % n, y = i / n
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                    for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                        guard nx >= 0, ny >= 0, nx < n, ny < n else { edge += 1; plate += 1; continue }
                        let j = ny * n + nx
                        if group[j] == g {
                            if label[j] < 0 { label[j] = id; stack.append(j) }
                        } else {
                            edge += 1
                            if group[j] == 0 { plate += 1 } else { border[j, default: 0] += 1 }
                            if g < 3, group[j] == 1 || group[j] == 2,
                               abs(logo.rgb(nx, ny) - logo.rgb(x, y)).max() < sameDark { edge -= 1; border[j, default: 0] -= 1; touching.append((id, j)) }
                        }
                    }
                }
                groups.append(g); areas.append(area); boxes.append((maxX - minX + 1) * (maxY - minY + 1)); edges.append(edge)
                squareness.append(Float(min(maxX - minX, maxY - minY) + 1) / Float(max(maxX - minX, maxY - minY) + 1)); needs.append(needed); borders.append(border)
                facing.append(edge > 0 ? Float(plate) / Float(edge) : 1)
            }
            kinds = [Kind](repeating: .fine, count: groups.count)
            lifts = [Float](repeating: 0, count: groups.count)
            let total = areas.reduce(0, +), dark = groups.indices.filter { groups[$0] < 3 }.reduce(0) { $0 + areas[$1] }
            let allDark = Float(dark) >= wholeLogoDark * Float(total)
            // Dark areas of nearly one colour that touch face the plate together.
            var root = Array(groups.indices)
            func top(_ p: Int) -> Int {
                var p = p
                while root[p] != p { root[p] = root[root[p]]; p = root[p] }
                return p
            }
            for (part, cell) in touching { root[top(part)] = top(label[cell]) }
            // A thin light rim along a dark part (glass edges, bevels) doesn't stand in for the plate.
            var plateSide = [Float](repeating: 0, count: groups.count), allSides = plateSide
            for p in groups.indices where groups[p] < 3 {
                var rim = 0, others = 0
                for (cell, count) in borders[p] {
                    let q = label[cell]
                    others += count
                    if groups[q] >= 3, Float(edges[q]) > rimThinness * Float(areas[q]),
                       facing[q] > 0.1 || (areas[q] * 20 < areas[p] && facing[p] > 0.3) { rim += count }
                }
                plateSide[top(p)] += facing[p] * Float(edges[p]) + Float(rim)
                allSides[top(p)] += facing[p] * Float(edges[p]) + Float(others)
            }
            for p in groups.indices where groups[p] < 3 && allSides[top(p)] > 0 { facing[p] = plateSide[top(p)] / allSides[top(p)] }
            var holds = [Int](repeating: 0, count: groups.count), holdsColour = holds
            // White or grey with something coloured on it counts as coloured.
            var showsColour = groups.map { $0 != 3 }
            for p in groups.indices where groups[p] != 3 && facing[p] < 0.1 && areas[p] >= 40 {
                for q in Set(borders[p].keys.map { label[$0] }) where groups[q] == 3 && facing[q] < 0.1 { showsColour[q] = true }
            }
            for p in groups.indices where groups[p] >= 2 && facing[p] < 0.1 {
                for host in Set(borders[p].keys.map { label[$0] }) where groups[host] < 3 && groups[host] < groups[p] {
                    holds[host] += areas[p]
                    if showsColour[p] { holdsColour[host] += areas[p] }
                }
            }
            for p in groups.indices where groups[p] < 3 && (allDark || facing[p] >= facingPlate) {
                let area = Float(areas[p]), filled = area + Float(holds[p])
                if filled >= backdropSolidity * Float(boxes[p]) {
                    if filled >= backdropSize * Float(n * n), Float(holdsColour[p]) >= readableInside * area { continue }
                    if filled >= panelSize * Float(n * n), squareness[p] > 0.85, Float(holds[p]) >= readableInside * area { hasPanel = true; continue }
                }
                if groups[p] == 1 {
                    kinds[p] = .flip
                } else {
                    // Enough for the lighter quarter of the part to read on the plate; its darker
                    // tones read against that.
                    let sorted = needs[p].sorted()
                    kinds[p] = .lift
                    lifts[p] = min(sorted[sorted.count / 4], 0.45)
                }
            }
            // What is drawn inside a flipped part flips with it, or a white letter would vanish
            // on a black badge turned white.
            for p in groups.indices where groups[p] == 3 && kinds[p] == .fine {
                var beside = 0, all = Int((facing[p] / max(1 - facing[p], 1e-3) * Float(borders[p].values.reduce(0, +))).rounded())
                for (cell, count) in borders[p] {
                    all += count
                    if kinds[label[cell]] == .flip { beside += count }
                }
                if all > 0, Float(beside) / Float(all) > 0.8 { kinds[p] = .flip }
            }
        }
    }

    /// `values` carried two cells out from the logo's parts onto the cells around them.
    private static func spread(_ values: [Float], into label: [Int]) -> [Float] {
        var out = values
        for y in 0..<side {
            for x in 0..<side where label[y * side + x] < 0 {
                var sum: Float = 0, count: Float = 0
                for ny in max(0, y - 2)...min(side - 1, y + 2) {
                    for nx in max(0, x - 2)...min(side - 1, x + 2) where label[ny * side + nx] >= 0 { sum += values[ny * side + nx]; count += 1 }
                }
                if count > 0 { out[y * side + x] = sum / count }
            }
        }
        return out
    }

    /// Grey turned inside out: black to near-white, white to near-black.
    static func flipped(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let (h, s, l) = hsl(c)
        return rgb(h, s, max(0.08, 0.95 - 0.87 * l))
    }

    /// The smallest amount added to every channel that makes `c` read on the plate.
    static func liftToRead(_ c: SIMD3<Float>, plateLuminance: Float) -> Float {
        func reads(_ d: Float) -> Bool { contrast(luminance(raised(c, by: d)), plateLuminance) >= raisedContrast }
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

    static func isGrey(_ c: SIMD3<Float>) -> Bool { c.max() - c.min() < greyChroma && (hsl(c).1 < greySaturation || c.max() < 0.12) }

    /// The colour, lightened until it reads on the plate.
    static func lighten(_ c: SIMD3<Float>, plateLuminance: Float) -> SIMD3<Float> {
        var (h, s, l) = hsl(c)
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
