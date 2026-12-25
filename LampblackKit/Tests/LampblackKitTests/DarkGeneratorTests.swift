import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import LampblackKit

/// Synthetic light icons in the macOS layout: a 824 px squircle plate centred on a 1024 canvas.
enum SyntheticIcon {
    static let plateRect = CGRect(x: 100, y: 100, width: 824, height: 824)

    static func make(plate: CGColor?, draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let plate {
            ctx.setFillColor(plate)
            ctx.addPath(CGPath(roundedRect: plateRect, cornerWidth: 185, cornerHeight: 185, transform: nil))
            ctx.fillPath()
        }
        draw(ctx)
        return ctx.makeImage()!
    }

    static func disc(_ ctx: CGContext, _ color: CGColor, radius: CGFloat = 200) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: 512 - radius, y: 512 - radius, width: radius * 2, height: radius * 2))
    }

    static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    static let red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)
}

struct Pixel {
    let r, g, b, a: Double
    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
}

func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> Pixel {
    let c = NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    return Pixel(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent)
}

@Suite(.serialized) struct DarkGeneratorTests {
    static let plate = try! PlateCapture.capture()
    let generator = DarkGenerator(plate: DarkGeneratorTests.plate)

    @Test func plateAreaIsTheSystemPlateExactly() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { SyntheticIcon.disc($0, SyntheticIcon.red, radius: 120) }
        let dark = try generator.generate(light: light)
        let out = try #require(dark.image(pixels: 512))
        let system = try #require(Self.plate.image(pixels: 512))

        // A point on the plate well away from the logo.
        for (x, y) in [(256, 80), (90, 256), (256, 430), (420, 256)] {
            let a = pixel(out, x, y), b = pixel(system, x, y)
            #expect(abs(a.r - b.r) < 0.01 && abs(a.g - b.g) < 0.01 && abs(a.b - b.b) < 0.01, "at \(x),\(y)")
        }
    }

    @Test func colouredLogoKeepsItsColour() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { SyntheticIcon.disc($0, SyntheticIcon.red) }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        let c = pixel(out, 512, 512)
        #expect(c.r > 0.8 && c.g < 0.2 && c.b < 0.2)
    }

    @Test func icnsHoldsTheLightIconAndTheDarkSet() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { SyntheticIcon.disc($0, SyntheticIcon.black) }
        let icns = try IcnsFile(data: generator.generate(light: light).icns(light: light))
        let dark = try #require(icns.darkSet)

        #expect(icns.entries.map(\.type) == IcnsBuilder.sizeTypes.map(\.type))
        #expect(dark.entries.map(\.type) == IcnsBuilder.sizeTypes.map(\.type))
        #expect(pixel(try icns.image(for: "ic10"), 512, 512).luminance < 0.1)
        #expect(pixel(try dark.image(for: "ic10"), 512, 512).luminance > 0.7)
        #expect(pixel(try dark.image(for: "ic11"), 16, 16).luminance > 0.5)
    }

    @Test func blackLogoIsLightenedToStayVisible() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { SyntheticIcon.disc($0, SyntheticIcon.black) }
        let dark = try generator.generate(light: light)
        let out = try #require(dark.image(pixels: 1024))
        #expect(pixel(out, 512, 512).luminance > 0.7)
        #expect(dark.needsReview == nil)
    }

    /// Like Minecraft's creeper: a black logo on a coloured plate takes the plate's colour, so the
    /// app keeps its colour on the dark plate instead of turning white.
    @Test func blackLogoOnColouredPlateTakesThePlateColour() throws {
        let green = CGColor(srgbRed: 0.4, green: 0.65, blue: 0.27, alpha: 1)
        let light = SyntheticIcon.make(plate: green) { SyntheticIcon.disc($0, SyntheticIcon.black) }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        let c = pixel(out, 512, 512)
        #expect(c.g > c.r + 0.15 && c.g > c.b + 0.15 && c.g > 0.5)
    }

    @Test func iconWithoutPlateGoesOnTheSystemPlate() throws {
        let light = SyntheticIcon.make(plate: nil) { SyntheticIcon.disc($0, SyntheticIcon.red, radius: 400) }
        let out = try #require(try generator.generate(light: light).image(pixels: 512))
        let system = try #require(Self.plate.image(pixels: 512))
        let center = pixel(out, 256, 256)
        #expect(center.r > 0.8 && center.g < 0.2)
        // Between the shape and the plate's top edge is plate: not red, not transparent.
        let corner = pixel(out, 256, 70), plateCorner = pixel(system, 256, 70)
        #expect(abs(corner.r - plateCorner.r) < 0.02 && corner.a > 0.99)
    }

    @Test func noisyPlateNeedsReview() throws {
        var rng = SystemRandomNumberGenerator()
        // A textured plate that still has the rounded plate outline.
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            ctx.addPath(CGPath(roundedRect: SyntheticIcon.plateRect, cornerWidth: 185, cornerHeight: 185, transform: nil))
            ctx.clip()
            for _ in 0..<4000 {
                ctx.setFillColor(CGColor(srgbRed: .random(in: 0...1, using: &rng), green: .random(in: 0...1, using: &rng),
                                         blue: .random(in: 0...1, using: &rng), alpha: 1))
                ctx.fill(CGRect(x: .random(in: 100...900, using: &rng), y: .random(in: 100...900, using: &rng), width: 24, height: 24))
            }
        }
        #expect(try generator.generate(light: light).needsReview != nil)
    }

    @Test func producesEveryIcnsSize() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { SyntheticIcon.disc($0, SyntheticIcon.red) }
        let dark = try generator.generate(light: light)
        for (_, pixels) in IcnsBuilder.sizeTypes {
            #expect(dark.image(pixels: pixels)?.width == pixels)
        }
    }

    /// Icons that fill the canvas edge to edge have a background too: it goes, instead of the whole
    /// square being shrunk onto the dark plate.
    @Test func fullBleedSquareLosesItsBackground() throws {
        let light = SyntheticIcon.make(plate: nil) { ctx in
            ctx.setFillColor(SyntheticIcon.white)
            ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
            SyntheticIcon.disc(ctx, SyntheticIcon.red, radius: 250)
        }
        let dark = try generator.generate(light: light)
        let out = try #require(dark.image(pixels: 1024))
        let c = pixel(out, 512, 512)
        #expect(c.r > 0.8 && c.g < 0.2, "\(c)")
        #expect(try isSystemPlate(out, 512, 180))
        #expect(try isSystemPlate(out, 180, 512))
        #expect(dark.needsReview == nil)
    }

    /// Like the white hand in AdBlock's red sign: the background's colour closed in by a badge is
    /// drawn on it, all of it or none, never cut to pieces.
    @Test func whiteSignInABadgeOnWhiteIsNotCutUp() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            SyntheticIcon.disc(ctx, SyntheticIcon.red, radius: 300)
            ctx.setFillColor(SyntheticIcon.white)
            ctx.fill(CGRect(x: 392, y: 480, width: 240, height: 64))
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        let bar = [420, 512, 600].map { pixel(out, $0, 512).luminance }
        #expect(bar.max()! - bar.min()! < 0.05, "\(bar)")
        #expect(pixel(out, 512, 330).r > 0.8)
    }

    /// Like Sudoku's digits: the black part beside a blue one has nothing but the plate to read
    /// against, so it turns light while the blue keeps its colour.
    @Test func blackPartBesideAColouredOneTurnsLight() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            ctx.setFillColor(SyntheticIcon.black)
            ctx.fill(CGRect(x: 300, y: 380, width: 150, height: 264))
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 574, y: 380, width: 150, height: 264))
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        #expect(pixel(out, 375, 512).luminance > 0.7)
        let blue = pixel(out, 649, 512)
        #expect(blue.b > 0.9 && blue.r < 0.25, "\(blue)")
    }

    /// Like NoteGlow: a black panel nearly as big as the plate, with a white letter on it, is what
    /// the letter reads against. It stays dark rather than turning into a bright tile.
    @Test func bigDarkPanelStaysDark() throws {
        let green = CGColor(srgbRed: 0.55, green: 0.78, blue: 0.55, alpha: 1)
        let light = SyntheticIcon.make(plate: green) { ctx in
            ctx.setFillColor(SyntheticIcon.black)
            ctx.addPath(CGPath(roundedRect: SyntheticIcon.plateRect.insetBy(dx: 70, dy: 70), cornerWidth: 130, cornerHeight: 130, transform: nil))
            ctx.fillPath()
            ctx.setFillColor(SyntheticIcon.white)
            ctx.fill(CGRect(x: 420, y: 340, width: 184, height: 344))
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        #expect(pixel(out, 512, 512).luminance > 0.8)
        #expect(pixel(out, 300, 512).luminance < 0.15, "\(pixel(out, 300, 512))")
    }

    /// Like MBL's rocket: both colours of a two-tone plate are background, so no piece of the
    /// second one is left beside the logo.
    @Test func twoToneBackgroundLeavesNoPieces() throws {
        let light = SyntheticIcon.make(plate: CGColor(srgbRed: 0.25, green: 0.2, blue: 0.26, alpha: 1)) { ctx in
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: SyntheticIcon.plateRect, cornerWidth: 185, cornerHeight: 185, transform: nil))
            ctx.clip()
            ctx.setFillColor(SyntheticIcon.red)
            ctx.fillEllipse(in: CGRect(x: -100, y: -100, width: 800, height: 800))
            ctx.restoreGState()
            SyntheticIcon.disc(ctx, SyntheticIcon.white, radius: 170)
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        #expect(pixel(out, 512, 512).luminance > 0.8)
        for (x, y) in [(200, 800), (300, 600), (600, 850), (330, 450), (800, 250)] { #expect(try isSystemPlate(out, x, y), "at \(x),\(y)") }
    }

    @Test func curvedGradientPlateLeavesNoTraces() throws {
        // A diagonal three-stop gradient plate, like Canva's, with a white logo.
        let light = SyntheticIcon.make(plate: nil) { ctx in
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: SyntheticIcon.plateRect, cornerWidth: 185, cornerHeight: 185, transform: nil))
            ctx.clip()
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
                CGColor(srgbRed: 0.0, green: 0.8, blue: 0.8, alpha: 1), CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1),
                CGColor(srgbRed: 0.5, green: 0.2, blue: 0.9, alpha: 1),
            ] as CFArray, locations: [0, 0.6, 1])!
            ctx.drawLinearGradient(g, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
            ctx.restoreGState()
            SyntheticIcon.disc(ctx, SyntheticIcon.white, radius: 150)
        }
        let dark = try generator.generate(light: light)
        let out = try #require(dark.image(pixels: 512))
        let system = try #require(Self.plate.image(pixels: 512))
        for (x, y) in [(80, 120), (120, 80), (430, 400), (400, 440), (256, 60), (60, 256)] {
            let a = pixel(out, x, y), b = pixel(system, x, y)
            #expect(max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) < 0.03, "at \(x),\(y)")
        }
        // The white logo takes the gradient, stretched over it: teal at its top left, purple at its bottom right.
        let topLeft = pixel(out, 211, 211), bottomRight = pixel(out, 301, 301)
        #expect(topLeft.g > bottomRight.g + 0.2 && bottomRight.r > topLeft.r + 0.1, "\(topLeft) \(bottomRight)")
    }

    @Test func darkShadingInsideALightLogoIsKept() throws {
        // A light grey logo with a black stripe through it: the stripe reads against the logo.
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.75, green: 0.75, blue: 0.8, alpha: 1), radius: 250)
            ctx.setFillColor(SyntheticIcon.black)
            ctx.fill(CGRect(x: 300, y: 495, width: 424, height: 34))
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        #expect(pixel(out, 512, 512).luminance < 0.2)
    }

    /// Like a bronze lamp drawn in two shades: the whole logo is lifted to read on the dark plate,
    /// but its darker band stays darker and its colour stays brown instead of both shades
    /// flattening into one tone.
    @Test func darkColouredLogoKeepsItsShading() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.3, green: 0.2, blue: 0.12, alpha: 1), radius: 250)
            SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.18, green: 0.11, blue: 0.07, alpha: 1), radius: 110)
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        let lighter = pixel(out, 512 + 180, 512), darker = pixel(out, 512, 512)
        #expect(lighter.luminance > darker.luminance + 0.05, "\(lighter) \(darker)")
        #expect(lighter.r > lighter.g + 0.05 && lighter.g > lighter.b + 0.03, "\(lighter)")
        #expect(lighter.luminance > 0.3)
    }

    /// The pixels just outside a logo's edge on a white plate are plate, so on the dark plate they
    /// show the dark plate, not a pale outline around the logo.
    @Test func logoEdgeLeavesNoLightOutline() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { SyntheticIcon.disc($0, SyntheticIcon.red) }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        let system = try #require(Self.plate.image(pixels: 1024))
        for x in [712, 713, 714] {
            #expect(pixel(out, x, 512).luminance <= pixel(system, x, 512).luminance + 0.02, "at \(x)")
        }
    }

    /// Like the tan rim on a bronze lamp drawn on a cream plate: a part of the logo in a slightly
    /// darker plate colour, closed in by the rest of the logo, is logo, not a shadow to drop.
    @Test func plateColouredPartInsideTheLogoIsKept() throws {
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.3, green: 0.2, blue: 0.12, alpha: 1), radius: 250)
            SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.82, green: 0.82, blue: 0.82, alpha: 1), radius: 150)
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        #expect(pixel(out, 512, 512).luminance > 0.6)
    }

    @Test func legacyIcnsFormatsLoad() throws {
        // MakePDF.icns only has the old run-length entries (is32, il32 and masks).
        let folder = try TempFolder()
        let legacy = try Data(contentsOf: URL(fileURLWithPath: "/System/Library/Image Capture/Automatic Tasks/MakePDF.app/Contents/Resources/MakePDF.icns"))
        let app = try TestApp.make(iconIcns: legacy, in: folder.url)
        let image = try AppIconSource.originalLightIcon(of: app.url)
        #expect(image.width == 1024)
        #expect(TestImages.centerColor(of: image) != .other || pixel(image, 512, 512).a > 0)
    }

    /// Pixel at (x, y) of `out` matches the system plate there.
    func isSystemPlate(_ out: CGImage, _ x: Int, _ y: Int) throws -> Bool {
        let a = pixel(out, x, y), b = pixel(try #require(Self.plate.image(pixels: out.width)), x, y)
        return max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) < 0.03
    }

    @Test func logoDropShadowOnLightPlateIsNotLifted() throws {
        // VS Code style: a soft light-grey shadow under a blue logo on a white plate.
        let light = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
            ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 6, color: CGColor(gray: 0, alpha: 0.15))
            SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1), radius: 200)
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        // Just below the disc, where only the light icon's shadow was.
        #expect(try isSystemPlate(out, 512, 512 + 200 + 14), "shadow lifted as logo")
    }

    @Test func longShadowOnColouredPlateIsNotLifted() throws {
        // Blockbench style: a darker band of the plate colour running from the logo to the edge.
        let blue = CGColor(srgbRed: 0.1, green: 0.55, blue: 0.85, alpha: 1)
        let light = SyntheticIcon.make(plate: blue) { ctx in
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: SyntheticIcon.plateRect, cornerWidth: 185, cornerHeight: 185, transform: nil))
            ctx.clip()
            ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.45, blue: 0.7, alpha: 1))
            ctx.move(to: CGPoint(x: 400, y: 400)); ctx.addLine(to: CGPoint(x: 600, y: 400))
            ctx.addLine(to: CGPoint(x: 1000, y: 0)); ctx.addLine(to: CGPoint(x: 800, y: 0)); ctx.fillPath()
            ctx.restoreGState()
            SyntheticIcon.disc(ctx, SyntheticIcon.white, radius: 150)
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        // Top-left image coordinates: the band runs down-right from the disc.
        #expect(try isSystemPlate(out, 760, 820), "long shadow lifted as logo")
        let c = pixel(out, 512, 512)
        #expect(c.b > 0.7 && c.r < 0.3, "white logo should take the plate's blue: \(c)")
    }

    @Test func colouredDetailInAWhiteLogoKeepsItsColour() throws {
        let blue = CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1)
        let light = SyntheticIcon.make(plate: blue) { ctx in
            SyntheticIcon.disc(ctx, SyntheticIcon.white, radius: 250)
            ctx.setFillColor(SyntheticIcon.red)
            ctx.fill(CGRect(x: 300, y: 490, width: 424, height: 44))
        }
        let out = try #require(try generator.generate(light: light).image(pixels: 1024))
        let disc = pixel(out, 512, 400), stripe = pixel(out, 512, 512)
        #expect(disc.b > 0.7 && disc.r < 0.3, "\(disc)")
        #expect(stripe.r > 0.8 && stripe.g < 0.2, "\(stripe)")
    }

    @Test func darkPlateIconsAreReplacedToo() throws {
        let light = SyntheticIcon.make(plate: CGColor(srgbRed: 0.15, green: 0.1, blue: 0.25, alpha: 1)) {
            SyntheticIcon.disc($0, SyntheticIcon.white, radius: 150)
        }
        let dark = try generator.generate(light: light)
        let out = try #require(dark.image(pixels: 1024))
        #expect(try isSystemPlate(out, 512, 140))
        #expect(dark.needsReview == nil)
        // So dark a plate has no colour worth carrying over: the logo stays white.
        #expect(pixel(out, 512, 512).luminance > 0.9)
    }

    @Test func iconWithItsOwnPlateIsFinished() throws {
        let finished = SyntheticIcon.make(plate: SyntheticIcon.black) { SyntheticIcon.disc($0, SyntheticIcon.red) }
        let logo = SyntheticIcon.make(plate: nil) { SyntheticIcon.disc($0, SyntheticIcon.red, radius: 400) }
        #expect(generator.isFinishedIcon(finished))
        #expect(!generator.isFinishedIcon(logo))
    }

    /// Only a bare light logo, set on the light plate: Lampblack makes the dark icon from it.
    @Test func ownLightLogoGoesOnTheLightPlateAndMakesTheDarkIcon() throws {
        let lightPlate = try PlateCapture.capture(dark: false)
        let logo = SyntheticIcon.make(plate: nil) { SyntheticIcon.disc($0, SyntheticIcon.red, radius: 300) }
        let own = OwnIcon(dark: nil, light: .init(image: logo, onPlate: true), darkPlate: Self.plate, lightPlate: lightPlate)
        #expect(own.own == .darkAndLight)

        let icns = try IcnsFile(data: own.icns(appLight: logo))
        let light = try icns.image(for: "ic09"), dark = try #require(icns.darkSet).image(for: "ic09")
        #expect(pixel(light, 256, 256).r > 0.8 && pixel(light, 256, 256).g < 0.2)
        #expect(pixel(light, 256, 70).luminance > 0.8 && pixel(light, 256, 70).a > 0.99)
        #expect(pixel(dark, 256, 256).r > 0.8 && pixel(dark, 256, 256).g < 0.2)
        #expect(pixel(dark, 256, 70).luminance < 0.2 && pixel(dark, 256, 70).a > 0.99)
    }
}
