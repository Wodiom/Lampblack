import AppKit
import Foundation
import Testing
@testable import LampblackKit

@Suite(.serialized) struct PlateCaptureTests {
    /// What macOS draws for `app` in Dark at `pixels`.
    func systemDarkRender(_ app: URL, pixels: Int) -> NSBitmapImageRep {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    @Test func capturedPlateMatchesSystemDarkPlate() throws {
        let folder = try TempFolder()
        // An icns-only app with a small logo in the middle: macOS puts it on its dark plate.
        let logo = TestImages.solid(red: 1, green: 0, blue: 0, size: 1024, insetFraction: 0.4)
        let app = try TestApp.make(iconIcns: IcnsBuilder.build(light: logo, dark: logo), in: folder.url, name: "Ref")

        let plate = try PlateCapture.capture(sizes: [512])
        let mine = NSBitmapImageRep(cgImage: try #require(plate.image(pixels: 512)))
        let system = systemDarkRender(app.url, pixels: 512)

        // Compare the plate's outer ring, where the reference logo doesn't reach.
        var worst = 0, compared = 0
        for y in stride(from: 0, to: 512, by: 3) {
            for x in stride(from: 0, to: 512, by: 3) where x < 60 || x > 452 || y < 60 || y > 452 {
                let a = mine.colorAt(x: x, y: y)!, b = system.colorAt(x: x, y: y)!
                let d = [a.redComponent - b.redComponent, a.greenComponent - b.greenComponent,
                         a.blueComponent - b.blueComponent, a.alphaComponent - b.alphaComponent]
                    .map { Int((abs($0) * 255).rounded()) }.max()!
                worst = max(worst, d)
                compared += 1
            }
        }
        #expect(compared > 1000)
        #expect(worst <= 1, "worst \(worst)")
    }

    @Test func plateIsDarkAndOpaqueInTheMiddle() throws {
        let plate = try PlateCapture.capture(sizes: [256])
        let rep = NSBitmapImageRep(cgImage: try #require(plate.image(pixels: 256)))
        let c = rep.colorAt(x: 128, y: 128)!.usingColorSpace(.sRGB)!
        #expect(c.alphaComponent == 1)
        #expect(c.redComponent < 0.2 && c.greenComponent < 0.2 && c.blueComponent < 0.2)
        #expect(rep.colorAt(x: 1, y: 1)!.alphaComponent == 0)
    }

    @Test func lightPlateIsLightAndOpaqueInTheMiddle() throws {
        let plate = try PlateCapture.capture(sizes: [256], dark: false)
        let rep = NSBitmapImageRep(cgImage: try #require(plate.image(pixels: 256)))
        let c = rep.colorAt(x: 128, y: 128)!.usingColorSpace(.sRGB)!
        #expect(c.alphaComponent == 1)
        #expect(c.redComponent > 0.8 && c.greenComponent > 0.8 && c.blueComponent > 0.8)
        #expect(rep.colorAt(x: 1, y: 1)!.alphaComponent == 0)
    }
}
