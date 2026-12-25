import CoreGraphics
import Foundation
import simd

/// The logo lifted off a light icon, on a transparent 1024 canvas, already positioned
/// where it belongs on the system plate.
struct ExtractedLogo {
    enum Kind {
        /// Lifted off the icon's own background.
        case logo
        /// An icon with no background of its own, set whole on the plate, as macOS does.
        case freeStanding
        /// A photo or scene that fills the icon: there is no logo to lift, so it covers the plate.
        case picture
    }

    var layer: Bitmap
    let kind: Kind
    /// The light icon's own background, when the logo was lifted off one.
    var background: ColourField?
}

/// Splits a light icon into background and logo.
///
/// The icon's plate, whatever its size and corners, is scaled onto the system plate.
/// `LogoModel` says roughly where the logo is; the exact edge then comes from the pixels
/// themselves, each edge pixel being a mix of the background and the logo colour beside it.
enum LogoExtractor {
    static let size = 1024
    /// Free-standing shapes are fitted into this share of the plate.
    static let freeShapeScale: CGFloat = 0.8
    /// A plate is at least this share of the canvas, and this close to square.
    static let minPlateSide: CGFloat = 0.55
    static let maxPlateStretch: CGFloat = 1.06
    /// Below `background` a pixel is surely background, above `logo` surely logo.
    static let sureBackground: Float = 0.12
    static let sureLogo: Float = 0.88
    /// A logo covering more of the plate than this isn't one: the icon is a picture.
    static let pictureCoverage: Float = 0.86
    /// Share of the icon the model can't decide about, away from edges, above which there is no
    /// clean logo to lift (scenes, photos, whole objects drawn as the icon), when what would be
    /// lifted also fills the icon (`crowdedCoverage`). When next to no plain background shows
    /// (`littleBackground`), less doubt is enough.
    static let pictureDoubt: Float = 0.15
    static let crowdedPictureDoubt: Float = 0.04
    static let crowdedCoverage: Float = 0.45
    static let littleBackground: Float = 0.09
    /// A closed-in area on average this close to the background is in the background's colour.
    static let sameColour: Float = 0.08
    /// Colour changes smaller than this don't make an outline.
    static let cutStep: Float = 0.05
    /// Above `doubtfulCut` of the outline running through flat colour the model's reading is
    /// checked against colour alone; above `badCut` neither gave a clean logo.
    static let doubtfulCut: Float = 0.07
    static let badCut: Float = 0.22
    /// A hole shows the background; a closed-in area further from its colour than this is drawn.
    /// Holes the model is sure of may stray further, and so may small ones, which are mostly
    /// blurred edge.
    static let holeColour: Float = 0.13
    static let sureHoleColour: Float = 0.17
    static let smallHoleColour: Float = 0.25
    static let smallHole = 150
    /// How many cells from sure logo a half-sure cell still counts as its edge.
    static let edgeReach = 2
    /// Islands of fewer cells than this beside a much bigger logo are specks of the background.
    static let speckArea = 30
    /// Neighbouring cells whose colours differ by less than this belong to one evenly coloured
    /// area; areas of fewer cells than `minArea` are mostly edge.
    static let evenStep: Float = 0.03
    static let minArea = 12
    static let bigArea = 250
    /// An area whose colours spread this far leaked from one thing into another.
    static let leakSpread: Float = 0.12
    /// A big closed-in area this far from the background's colour is a panel, whatever the model says.
    static let panelColour: Float = 0.13
    /// Cells from the plate's edge where rim light can cut the background off from it.
    static let rimCells = 8
    /// Backgrounds and logo colours closer than this can't be told apart by colour, so the
    /// model's own soft edge is used.
    static let minEdgeContrast: Float = 0.1

    static func extract(light: CGImage, plateMask: Bitmap) throws -> ExtractedLogo {
        let icon = try Bitmap(light, pixels: size)
        guard let systemPlate = plateMask.opaqueBounds() else { throw GenerateError.emptyPlate }
        guard let bounds = icon.opaqueBounds() else {
            return ExtractedLogo(layer: Bitmap(width: size, height: size), kind: .freeStanding, background: nil)
        }
        guard let plate = plateBox(icon, bounds: bounds, plateMask: plateMask) else {
            let target = systemPlate.insetBy(dx: systemPlate.width * (1 - freeShapeScale) / 2,
                                             dy: systemPlate.height * (1 - freeShapeScale) / 2)
            return ExtractedLogo(layer: place(icon, from: bounds, into: fit(bounds.size, in: target)), kind: .freeStanding, background: nil)
        }
        let onPlate = place(icon, from: plate, into: systemPlate)
        let small = crop(onPlate, to: systemPlate, pixels: LogoModel.size)
        let raw = try LogoModel.logoShare(of: small)
        let areas = evenAreas(small)
        let around = ColourField(small, weights: outerWeights(raw, areas: areas), box: systemPlate)
        let resolved = decided(withoutFalseHoles(raw, icon: small, background: around), icon: small, background: around)
        if isPicture(raw, resolved: resolved) {
            return ExtractedLogo(layer: clipped(onPlate, to: plateMask), kind: .picture, background: nil)
        }
        var share = withoutSmudges(settled(resolved, model: raw, areas: areas, icon: small, background: around))
        // Judged before the splinters come off: many of them mean the icon has no clean logo.
        var cut = blindCut(withoutSmudges(settled(resolved, model: nil, areas: areas, icon: small, background: around)), icon: small)
        if cut > doubtfulCut {
            // The model's outline runs through flat colour somewhere. Going by the background's
            // colour alone does better on some of these (a white cloud on grey), worse on others.
            let byColour = withoutSmudges(settled(differing(from: around, icon: small), model: nil, areas: areas, icon: small, background: around))
            let colourCut = blindCut(byColour, icon: small), coverage = byColour.reduce(0, +) / Float(byColour.count)
            // It may not lose what the model is sure of, leaving out what is plainly the background's colour.
            let sure = raw.indices.filter { raw[$0] >= sureLogo && abs(small.rgb($0 % LogoModel.size, $0 / LogoModel.size) - around.cell($0)).max() > 0.04 }
            let keepsLogo = sure.reduce(0) { $0 + (byColour[$1] > 0.5 ? 1 : 0) } * 20 >= sure.count * 19
            if keepsLogo, colourCut < min(cut, blindCut(share, icon: small)) * 0.6, (0.01...crowdedCoverage * 1.3).contains(coverage) { (share, cut) = (byColour, colourCut) }
        }
        let background = ColourField(small, weights: backgroundWeights(share), box: systemPlate)
        // On a dark background a cut doesn't show: both sides of it end up dark.
        if cut > badCut, background.luminance >= 0.02 {
            return ExtractedLogo(layer: clipped(onPlate, to: plateMask), kind: .picture, background: nil)
        }
        let layer = matte(onPlate, share: share, background: background, box: systemPlate)
        return ExtractedLogo(layer: clipped(layer, to: plateMask), kind: .logo, background: background)
    }

    /// The box of the icon's own plate: a filled square or rounded square, on the macOS icon grid
    /// or filling the whole canvas. Nil for a free-standing shape.
    static func plateBox(_ icon: Bitmap, bounds: CGRect, plateMask: Bitmap) -> CGRect? {
        guard let systemPlate = plateMask.opaqueBounds() else { return nil }
        let long = max(bounds.width, bounds.height), short = min(bounds.width, bounds.height)
        guard short >= CGFloat(size) * minPlateSide, long / short <= maxPlateStretch else { return nil }
        var inside = 0, filled = 0
        for y in stride(from: Int(systemPlate.minY), to: Int(systemPlate.maxY), by: 6) {
            for x in stride(from: Int(systemPlate.minX), to: Int(systemPlate.maxX), by: 6) where plateMask.alpha(x, y) > 0.99 {
                inside += 1
                let u = (CGFloat(x) - systemPlate.minX) / systemPlate.width, v = (CGFloat(y) - systemPlate.minY) / systemPlate.height
                let sx = min(size - 1, Int(bounds.minX + u * bounds.width)), sy = min(size - 1, Int(bounds.minY + v * bounds.height))
                if icon.alpha(sx, sy) > 0.9 { filled += 1 }
            }
        }
        return inside > 0 && Double(filled) / Double(inside) > 0.97 ? bounds : nil
    }

    /// `icon` scaled so its outline lands on the system plate, when it is drawn on the macOS icon
    /// grid and has the plate's rounded shape.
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

    /// Icons drawn on the macOS grid sit in the same box as the system plate (824 px on 1024,
    /// with a margin). Art that fills the canvas is a free-standing shape, whatever its outline.
    static func followsIconGrid(_ icon: CGRect, _ plate: CGRect) -> Bool {
        let tolerance = CGFloat(size) * 0.04
        return abs(icon.minX - plate.minX) <= tolerance && abs(icon.minY - plate.minY) <= tolerance
            && abs(icon.maxX - plate.maxX) <= tolerance && abs(icon.maxY - plate.maxY) <= tolerance
    }

    /// The areas of background the logo closes in, such as the hole of a letter.
    static func enclosed(_ share: [Float]) -> [[Int]] {
        let n = LogoModel.size
        var seen = [Bool](repeating: false, count: n * n), areas: [[Int]] = []
        for start in share.indices where !seen[start] && share[start] < 0.5 {
            var area = [start], next = 0, open = false
            seen[start] = true
            while next < area.count {
                let i = area[next], x = i % n, y = i / n
                next += 1
                if x < 4 || y < 4 || x >= n - 4 || y >= n - 4 { open = true }
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < n && ny < n {
                    let j = ny * n + nx
                    if !seen[j], share[j] < 0.5 { seen[j] = true; area.append(j) }
                }
            }
            if !open { areas.append(area) }
        }
        return areas
    }

    /// `share` with every closed-in area counted as logo, leaving only the background around it.
    static func enclosedFilled(_ share: [Float]) -> [Float] {
        var out = share
        for area in enclosed(share) { for i in area { out[i] = 1 } }
        return out
    }

    /// `share` with closed-in areas that don't show the background's colour made logo: a red dot
    /// in a white ring on a blue plate is no hole.
    static func withoutFalseHoles(_ share: [Float], icon: Bitmap, background: ColourField) -> [Float] {
        let n = LogoModel.size
        var out = share
        for area in enclosed(share) {
            let isSure = area.reduce(0) { $0 + share[$1] } < 0.05 * Float(area.count)
            let limit = area.count < smallHole ? smallHoleColour : isSure ? sureHoleColour : holeColour
            let other = area.reduce(0) { $0 + (abs(icon.rgb($1 % n, $1 / n) - background.cell($1)).max() > limit ? 1 : 0) }
            if other * 2 > area.count { for i in area { out[i] = 1 } }
        }
        return out
    }

    /// `share` with the cells the model couldn't decide on settled by colour: the background's
    /// colour is background, anything clearly different is logo.
    static func decided(_ share: [Float], icon: Bitmap, background: ColourField) -> [Float] {
        let n = LogoModel.size
        return share.indices.map { i in
            let doubt = 1 - (2 * share[i] - 1) * (2 * share[i] - 1)
            guard doubt > 0.1 else { return share[i] }
            let c = icon.rgb(i % n, i / n), behind = background.cell(i)
            let away = isShadow(c, on: behind) ? 0 : abs(c - behind).max()
            return share[i] + (smoothstep(0.05, 0.18, away) - share[i]) * doubt
        }
    }

    /// The background's colour a little darker, as under a drop shadow. Only on a coloured
    /// background: a grey on white is as likely part of the logo.
    static func isShadow(_ c: SIMD3<Float>, on background: SIMD3<Float>) -> Bool {
        guard background.max() - background.min() > 0.25 else { return false }
        let scale = simd_dot(c, background) / max(simd_dot(background, background), 1e-6)
        return (0.6..<1).contains(scale) && abs(c - background * scale).max() < 0.05
    }

    /// How clearly each cell differs from `background`, 0...1.
    static func differing(from background: ColourField, icon: Bitmap) -> [Float] {
        let n = LogoModel.size
        return (0..<n * n).map { smoothstep(0.05, 0.18, abs(icon.rgb($0 % n, $0 / n) - background.cell($0)).max()) * icon.data[$0 * 4 + 3] }
    }

    /// Whether the icon is a picture rather than a logo on a background, going by how sure the
    /// model was (`share`) and how much logo there would be (`resolved`).
    static func isPicture(_ share: [Float], resolved: [Float]) -> Bool {
        let n = LogoModel.size, margin = 12
        let coverage = resolved.reduce(0, +) / Float(resolved.count)
        if coverage > pictureCoverage { return true }
        let high = Grid.maxFilter(share, side: n, radius: 3), low = Grid.minFilter(share, side: n, radius: 3)
        var doubtful = 0, plain = 0
        for y in margin..<n - margin {
            for x in margin..<n - margin {
                let i = y * n + x
                if share[i] > 0.2, share[i] < 0.8, high[i] - low[i] < 0.75 { doubtful += 1 }
                if high[i] < sureBackground { plain += 1 }
            }
        }
        let doubt = Float(doubtful) / Float(n * n), background = Float(plain) / Float(n * n)
        return (doubt > pictureDoubt && coverage > crowdedCoverage) || (doubt > crowdedPictureDoubt && background < littleBackground)
    }

    /// `share` without the patches the model half saw in a texture or a glow. A patch that isn't the
    /// edge of something surely logo stays or goes as a whole, by how likely it is on average.
    static func withoutSmudges(_ share: [Float]) -> [Float] {
        let n = LogoModel.size
        let near = Grid.maxFilter(share, side: n, radius: edgeReach)
        var out = share, seen = [Bool](repeating: false, count: n * n)
        for start in share.indices where !seen[start] && share[start] >= sureBackground && share[start] < sureLogo && near[start] < sureLogo {
            var patch = [start], next = 0, sum: Float = 0
            seen[start] = true
            while next < patch.count {
                let i = patch[next], x = i % n, y = i / n
                next += 1
                sum += share[i]
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < n && ny < n {
                    let j = ny * n + nx
                    if !seen[j], share[j] >= sureBackground, share[j] < sureLogo { seen[j] = true; patch.append(j) }
                }
            }
            let stays = sum / Float(patch.count) > 0.5
            for i in patch { out[i] = stays ? max(share[i], 0.95) : 0 }
        }
        // Specks: small sure areas standing alone.
        return withoutSpecks(out)
    }

    /// `share` without small islands, unless the whole logo is made of them.
    static func withoutSpecks(_ share: [Float]) -> [Float] {
        let n = LogoModel.size
        var out = share, seen = [Bool](repeating: false, count: n * n), islands: [[Int]] = []
        for start in share.indices where !seen[start] && share[start] >= sureBackground {
            var island = [start], next = 0
            seen[start] = true
            while next < island.count {
                let i = island[next], x = i % n, y = i / n
                next += 1
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < n && ny < n {
                    let j = ny * n + nx
                    if !seen[j], share[j] >= sureBackground { seen[j] = true; island.append(j) }
                }
            }
            islands.append(island)
        }
        let small = islands.filter { $0.count < speckArea }
        guard let largest = islands.map(\.count).max(), largest > speckArea * 20 else { return share }
        for island in small { for i in island { out[i] = 0 } }
        return out
    }

    struct EvenArea {
        var cells: [Int] = []
        /// Runs to the plate's edge, or to the rim light just inside it.
        var reachesEdge = false
        /// How far its colours lie apart (standard deviation of the widest channel).
        var spread: Float = 0
        var mean = SIMD3<Float>.zero
    }

    /// The icon cut into areas whose colour changes only gradually.
    static func evenAreas(_ icon: Bitmap) -> [EvenArea] {
        let n = LogoModel.size
        var seen = [Bool](repeating: false, count: n * n), areas: [EvenArea] = []
        for start in 0..<n * n where !seen[start] && icon.data[start * 4 + 3] > 0.5 {
            var area = EvenArea(cells: [start]), next = 0, sum = SIMD3<Float>.zero, squares = SIMD3<Float>.zero
            seen[start] = true
            while next < area.cells.count {
                let i = area.cells[next], x = i % n, y = i / n, c = icon.rgb(x, y)
                next += 1
                sum += c; squares += c * c
                if x < rimCells || y < rimCells || x >= n - rimCells || y >= n - rimCells { area.reachesEdge = true }
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                    guard nx >= 0, ny >= 0, nx < n, ny < n, icon.alpha(nx, ny) > 0.5 else { area.reachesEdge = true; continue }
                    let j = ny * n + nx
                    if !seen[j], abs(icon.rgb(nx, ny) - c).max() < evenStep { seen[j] = true; area.cells.append(j) }
                }
            }
            let count = Float(area.cells.count), mean = sum / count
            area.spread = max(0, (squares / count - mean * mean).max()).squareRoot()
            area.mean = mean
            areas.append(area)
        }
        return areas
    }

    /// Weights for the background around the logo: the parts that run to the plate's edge. A panel
    /// the model took for background isn't measured against its own colour that way.
    static func outerWeights(_ share: [Float], areas: [EvenArea]) -> [Float] {
        let filled = backgroundWeights(enclosedFilled(share))
        var outer = [Float](repeating: 0, count: filled.count)
        for area in areas where area.reachesEdge { for i in area.cells { outer[i] = filled[i] } }
        return outer.reduce(0, +) > Float(outer.count) * 0.05 ? outer : filled
    }

    /// `share` with each closed-in, evenly coloured area decided as a whole. The model can waver over
    /// a white letter in a badge on a white plate, and half a letter is worse than either answer.
    /// Areas in the background's colour inside the same piece of logo get one answer between them,
    /// so a word doesn't come out half drawn and half cut. Areas that run to the plate's edge are
    /// left as they are: a logo may fade into the background there.
    static func settled(_ share: [Float], model: [Float]?, areas: [EvenArea], icon: Bitmap, background: ColourField) -> [Float] {
        let n = LogoModel.size
        var out = share
        // What the logo's closed-in areas are painted with.
        var paints: [SIMD3<Float>] = [], dropped: [EvenArea] = []
        var openings: [(area: [Int], sum: Float, mean: SIMD3<Float>)] = [], isOpening = [Bool](repeating: false, count: n * n)
        // The colours of the background's bigger parts: a two-tone plate has more than one.
        let tones: [SIMD3<Float>] = areas.filter { area in
            guard let model, area.reachesEdge, area.cells.count >= bigArea * 4, area.spread < 0.08 else { return false }
            return area.cells.reduce(0) { $0 + model[$1] } < 0.3 * Float(area.cells.count)
        }.map(\.mean)
        for area in areas where area.cells.count >= minArea {
            let count = Float(area.cells.count)
            if area.reachesEdge {
                // The model called the area background; what colour alone made logo of it are
                // splinters.
                guard let model, area.cells.count >= bigArea / 4,
                      area.cells.reduce(0, { $0 + model[$1] }) < 0.3 * count else { continue }
                // A few sure cells are splinters too; many are a logo drawn in nearly the background's
                // shade, with its half-sure edge around them.
                let sure = area.cells.reduce(0) { $0 + (model[$1] >= sureLogo ? 1 : 0) }
                if sure > bigArea * 2 { continue }
                let keepsSure = sure * 4 > area.cells.count
                guard area.cells.reduce(0, { $0 + share[$1] }) < 0.4 * count else { continue }
                for i in area.cells where !keepsSure || model[i] < sureLogo {
                    let c = icon.rgb(i % n, i / n)
                    if abs(c - background.cell(i)).max() < 0.3 || tones.contains(where: { abs($0 - c).max() < 0.1 }) { out[i] = min(share[i], 0.02) }
                }
                continue
            }
            // Colours too far apart to be one thing: the area leaked from one into the other.
            let modelSum = model.map { model in area.cells.reduce(0) { $0 + model[$1] } } ?? 0
            if area.spread >= leakSpread, area.cells.count >= bigArea, (0.05 * count...0.6 * count).contains(modelSum) {
                for i in area.cells {
                    let away = abs(icon.rgb(i % n, i / n) - background.cell(i)).max()
                    out[i] = max(share[i], smoothstep(0.25, 0.45, away))
                }
                if area.cells.reduce(0, { $0 + out[$1] }) > 0.5 * count { decide(area.cells, isLogo: true, in: &out) }
                continue
            }
            let sum = area.cells.reduce(0) { $0 + share[$1] }
            let away = area.cells.reduce(0) { $0 + abs(icon.rgb($1 % n, $1 / n) - background.cell($1)).max() }
            let isTone = away >= sameColour * count && tones.contains { abs($0 - area.mean).max() < 0.05 }
            if isTone, model != nil, modelSum < 0.5 * count {
                decide(area.cells, isLogo: false, in: &out)
            } else if away < sameColour * count {
                openings.append((area.cells, sum, area.mean))
                for i in area.cells { isOpening[i] = true }
            } else {
                let isLogo = sum > 0.5 * count || (area.cells.count >= bigArea && away > panelColour * count && sum > 0.03 * count)
                decide(area.cells, isLogo: isLogo, in: &out)
                if isLogo, sum > 0.8 * count { paints.append(area.mean) }
                if !isLogo, area.cells.count >= bigArea / 4 { dropped.append(area) }
            }
        }
        for area in dropped where paints.contains(where: { abs($0 - area.mean).max() < 0.04 }) { decide(area.cells, isLogo: true, in: &out) }
        // The piece of logo each opening sits in: the connected logo cells around it.
        var piece = [Int](repeating: -1, count: n * n), pieces = 0
        for start in 0..<n * n where piece[start] < 0 && !isOpening[start] && out[start] > 0.5 {
            var stack = [start]
            piece[start] = pieces
            while let i = stack.popLast() {
                let x = i % n, y = i / n
                for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && ny >= 0 && nx < n && ny < n {
                    let j = ny * n + nx
                    if piece[j] < 0, !isOpening[j], out[j] > 0.5 { piece[j] = pieces; stack.append(j) }
                }
            }
            pieces += 1
        }
        var groups: [Int: [Int]] = [:]
        for (k, opening) in openings.enumerated() {
            var around: [Int: Int] = [:]
            for i in opening.area {
                let x = i % n, y = i / n
                for (nx, ny) in [(x + 2, y), (x - 2, y), (x, y + 2), (x, y - 2)] where nx >= 0 && ny >= 0 && nx < n && ny < n {
                    if piece[ny * n + nx] >= 0 { around[piece[ny * n + nx], default: 0] += 1 }
                }
            }
            groups[around.max { $0.value < $1.value }?.key ?? -1 - k, default: []].append(k)
        }
        for members in groups.values {
            let sum = members.reduce(0) { $0 + openings[$1].sum }, count = members.reduce(0) { $0 + openings[$1].area.count }
            let isPainted = members.contains { k in openings[k].area.count >= bigArea / 4 && paints.contains { abs($0 - openings[k].mean).max() < 0.04 } }
            for k in members { decide(openings[k].area, isLogo: isPainted || sum > 0.5 * Float(count), in: &out) }
        }
        return out
    }

    private static func decide(_ area: [Int], isLogo: Bool, in share: inout [Float]) {
        for i in area { share[i] = isLogo ? max(share[i], 0.98) : min(share[i], 0.02) }
    }

    /// How much of the logo's outline runs through one flat colour, 0...1. A real outline follows a
    /// change of colour; one that doesn't cuts something in half.
    static func blindCut(_ share: [Float], icon: Bitmap) -> Float {
        let n = LogoModel.size, margin = 8, reach = 3
        var outline = 0, blind = 0
        for y in margin..<n - margin {
            for x in margin..<n - margin where share[y * n + x] > 0.5 {
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] where share[(y + dy) * n + x + dx] <= 0.5 {
                    outline += 1
                    let step = abs(icon.rgb(x - dx * (reach - 1), y - dy * (reach - 1)) - icon.rgb(x + dx * reach, y + dy * reach)).max()
                    if step < cutStep { blind += 1 }
                }
            }
        }
        return outline > 0 ? Float(blind) / Float(outline) : 0
    }

    /// How far each cell can be trusted to show plain background: not near the logo, whose edge and
    /// shadow would tint it. When the logo leaves no such cell, whatever looks most like background.
    static func backgroundWeights(_ share: [Float]) -> [Float] {
        let n = LogoModel.size
        let near = Grid.maxFilter(share, side: n, radius: 2)
        var weights = near.map { $0 < sureBackground ? Float(1) : 0 }
        // The outermost cells carry the plate's rim light.
        for i in 0..<n {
            for d in 0..<4 {
                for j in [d * n + i, (n - 1 - d) * n + i, i * n + d, i * n + n - 1 - d] { weights[j] = 0 }
            }
        }
        if weights.reduce(0, +) < Float(n * n) * 0.002 { weights = share.map { max(0, 1 - $0) * max(0, 1 - $0) * 0.01 } }
        return weights
    }

    /// The logo on its own: coverage solved from the pixel's colour along the edge, and the light
    /// background's colour taken back out of every pixel it showed through.
    static func matte(_ icon: Bitmap, share: [Float], background: ColourField, box: CGRect) -> Bitmap {
        let n = LogoModel.size
        let low = Grid.minFilter(share, side: n, radius: 2), high = Grid.maxFilter(share, side: n, radius: 2)
        let cellW = Float(box.width) / Float(n), cellH = Float(box.height) / Float(n)
        let minX = Float(box.minX), minY = Float(box.minY)

        // The logo colour beside each edge cell: the pixel close by that is most logo and least
        // like the background.
        var strongest = [SIMD3<Float>](repeating: .zero, count: n * n), strength = [Float](repeating: 0, count: n * n)
        for cy in 0..<n {
            for cx in 0..<n where high[cy * n + cx] >= sureBackground && low[cy * n + cx] <= sureLogo {
                let i = cy * n + cx, y0 = Int(minY + Float(cy) * cellH), x0 = Int(minX + Float(cx) * cellW)
                for y in y0..<min(size, Int(minY + Float(cy + 1) * cellH) + 1) {
                    for x in x0..<min(size, Int(minX + Float(cx + 1) * cellW) + 1) where icon.alpha(x, y) > 0.9 {
                        let c = icon.rgb(x, y), s = share[i] * simd_distance(c, background.color(x, y))
                        if s > strength[i] { strength[i] = s; strongest[i] = c }
                    }
                }
            }
        }
        var beside = strongest
        for cy in 0..<n {
            for cx in 0..<n where high[cy * n + cx] >= sureBackground && low[cy * n + cx] <= sureLogo {
                var best: Float = -1
                for ny in max(0, cy - 2)...min(n - 1, cy + 2) {
                    for nx in max(0, cx - 2)...min(n - 1, cx + 2) {
                        let j = ny * n + nx, away = Float((nx - cx) * (nx - cx) + (ny - cy) * (ny - cy))
                        let s = strength[j] / (1 + away * 0.15)
                        if s > best { best = s; beside[cy * n + cx] = strongest[j] }
                    }
                }
            }
        }

        var logo = Bitmap(width: size, height: size)
        for y in max(0, Int(box.minY))..<min(size, Int(box.maxY.rounded(.up))) {
            for x in max(0, Int(box.minX))..<min(size, Int(box.maxX.rounded(.up))) {
                let alpha = icon.alpha(x, y)
                guard alpha > 0 else { continue }
                let fx = (Float(x) + 0.5 - minX) / cellW, fy = (Float(y) + 0.5 - minY) / cellH
                let i = min(n - 1, max(0, Int(fy))) * n + min(n - 1, max(0, Int(fx)))
                guard high[i] >= sureBackground else { continue }
                let c = icon.rgb(x, y)
                if low[i] > sureLogo {
                    logo.set(x, y, c, alpha)
                    continue
                }
                let soft = Grid.sample(share, side: n, fx - 0.5, fy - 0.5)
                let behind = background.color(x, y), toLogo = beside[i] - behind, length = simd_length_squared(toLogo)
                var t = soft
                if length > minEdgeContrast * minEdgeContrast {
                    t = min(max(simd_dot(c - behind, toLogo) / length, 0), 1)
                    // Nothing far from where the model saw logo (a shadow), and everything well
                    // inside it (a detail in the background's colour).
                    t = max(min(t, soft * 3), smoothstep(0.7, 0.97, soft))
                }
                guard t > 0.02 else { continue }
                let own = t > 0.98 ? c : t > 0.25 ? simd_clamp((c - behind * (1 - t)) / t, .zero, .one) : beside[i]
                logo.set(x, y, own, t * alpha)
            }
        }
        return logo
    }

    static func clipped(_ layer: Bitmap, to mask: Bitmap) -> Bitmap {
        var out = layer
        for i in stride(from: 3, to: out.data.count, by: 4) { out.data[i] *= mask.data[i] }
        return out
    }

    /// `box` of `source`, averaged down to a `pixels` square, see-through parts and all.
    static func crop(_ source: Bitmap, to box: CGRect, pixels: Int) -> Bitmap {
        var out = Bitmap(width: pixels, height: pixels)
        let w = box.width / CGFloat(pixels), h = box.height / CGFloat(pixels)
        for y in 0..<pixels {
            for x in 0..<pixels {
                var colour = SIMD3<Float>.zero, alpha: Float = 0, count: Float = 0
                let x0 = Int(box.minX + CGFloat(x) * w), x1 = max(x0 + 1, Int(box.minX + CGFloat(x + 1) * w))
                let y0 = Int(box.minY + CGFloat(y) * h), y1 = max(y0 + 1, Int(box.minY + CGFloat(y + 1) * h))
                for sy in y0..<min(source.height, y1) {
                    for sx in x0..<min(source.width, x1) {
                        let a = source.alpha(sx, sy)
                        colour += source.rgb(sx, sy) * a; alpha += a; count += 1
                    }
                }
                if alpha > 0 { out.set(x, y, colour / alpha, alpha / count) }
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
            // Past the canvas edge the edge pixel goes on, so art that fills the canvas keeps a solid rim.
            let x = min(max(x0 + dx, 0), b.width - 1), y = min(max(y0 + dy, 0), b.height - 1)
            let a = b.alpha(x, y) * w
            color += b.rgb(x, y) * a
            alpha += a
        }
        return alpha > 0 ? (color / alpha, alpha) : (color, 0)
    }
}

/// The colour of the icon's background everywhere on the plate, also behind the logo, where it is
/// filled in smoothly from what shows around it.
struct ColourField {
    let box: CGRect
    private let side = LogoModel.size
    private var cells: [SIMD3<Float>]

    /// `small` is the icon's plate on the model's grid, `box` where that plate sits on the 1024
    /// canvas, and `weights` how much each cell counts as background.
    init(_ small: Bitmap, weights: [Float], box: CGRect) {
        self.box = box
        // Pull: average the background down until a level has no gaps. Push: fill the gaps of each
        // finer level from the coarser one.
        var side = LogoModel.size
        var levels: [(side: Int, colour: [SIMD3<Float>], weight: [Float])] = [(side, (0..<side * side).map { small.rgb($0 % side, $0 / side) },
                                                                              weights.indices.map { weights[$0] * small.data[$0 * 4 + 3] })]
        while side > 1 {
            let (_, colour, weight) = levels.last!, half = side / 2
            var c = [SIMD3<Float>](repeating: .zero, count: half * half), w = [Float](repeating: 0, count: half * half)
            for y in 0..<side {
                for x in 0..<side {
                    let i = y * side + x, j = (y / 2) * half + x / 2
                    c[j] += colour[i] * weight[i]; w[j] += weight[i]
                }
            }
            for j in c.indices where w[j] > 0 { c[j] /= w[j]; w[j] = min(1, w[j]) }
            levels.append((half, c, w)); side = half
        }
        var filled = levels.last!.colour
        for (side, colour, weight) in levels.dropLast().reversed() {
            let half = side / 2
            var next = [SIMD3<Float>](repeating: .zero, count: side * side)
            for y in 0..<side {
                for x in 0..<side {
                    let i = y * side + x, w = weight[i]
                    let above = w < 1 ? Grid.sample(filled, side: half, Float(x) / 2 - 0.25, Float(y) / 2 - 0.25) : .zero
                    next[i] = colour[i] * w + above * (1 - w)
                }
            }
            filled = next
        }
        cells = filled
    }

    func cell(_ i: Int) -> SIMD3<Float> { cells[i] }

    /// Mean luminance across the plate. The system's dark plate is near 0.01.
    var luminance: Float {
        var sum: Float = 0
        for i in stride(from: 0, to: cells.count, by: 97) { sum += ContrastFixer.luminance(simd_clamp(cells[i], .zero, .one)) }
        return sum / Float((cells.count + 96) / 97)
    }

    /// The background's colour at pixel (x, y) of the 1024 canvas.
    func color(_ x: Int, _ y: Int) -> SIMD3<Float> {
        Grid.sample(cells, side: side, (Float(x) + 0.5 - Float(box.minX)) / Float(box.width) * Float(side) - 0.5,
                    (Float(y) + 0.5 - Float(box.minY)) / Float(box.height) * Float(side) - 0.5)
    }
}

/// Square grids of values, row by row.
enum Grid {
    static func sample(_ v: [Float], side: Int, _ x: Float, _ y: Float) -> Float {
        let (x0, x1, tx) = span(x, side), (y0, y1, ty) = span(y, side)
        let top = v[y0 * side + x0] * (1 - tx) + v[y0 * side + x1] * tx
        return top * (1 - ty) + (v[y1 * side + x0] * (1 - tx) + v[y1 * side + x1] * tx) * ty
    }

    static func sample(_ v: [SIMD3<Float>], side: Int, _ x: Float, _ y: Float) -> SIMD3<Float> {
        let (x0, x1, tx) = span(x, side), (y0, y1, ty) = span(y, side)
        let top = v[y0 * side + x0] * (1 - tx) + v[y0 * side + x1] * tx
        return top * (1 - ty) + (v[y1 * side + x0] * (1 - tx) + v[y1 * side + x1] * tx) * ty
    }

    @inline(__always) private static func span(_ f: Float, _ side: Int) -> (Int, Int, Float) {
        let c = min(max(f, 0), Float(side - 1)), i = Int(c)
        return (i, min(side - 1, i + 1), c - Float(i))
    }

    static func maxFilter(_ v: [Float], side: Int, radius: Int) -> [Float] { filter(v, side, radius) { max($0, $1) } }
    static func minFilter(_ v: [Float], side: Int, radius: Int) -> [Float] { filter(v, side, radius) { min($0, $1) } }

    /// `pick` over a (2r+1)² square, clamped at the edges. Two passes (rows, columns).
    @inline(__always) private static func filter(_ v: [Float], _ side: Int, _ r: Int, _ pick: (Float, Float) -> Float) -> [Float] {
        var rows = v, out = v
        for y in 0..<side {
            for x in 0..<side {
                var m = v[y * side + x]
                for k in max(0, x - r)...min(side - 1, x + r) { m = pick(m, v[y * side + k]) }
                rows[y * side + x] = m
            }
        }
        for y in 0..<side {
            for x in 0..<side {
                var m = rows[y * side + x]
                for k in max(0, y - r)...min(side - 1, y + r) { m = pick(m, rows[k * side + x]) }
                out[y * side + x] = m
            }
        }
        return out
    }
}

@inline(__always) func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}
