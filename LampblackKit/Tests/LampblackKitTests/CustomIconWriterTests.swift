import AppKit
import Foundation
import Testing
@testable import LampblackKit

/// Writes real custom icons, so these run one at a time against throwaway bundles.
@Suite(.serialized) struct CustomIconWriterTests {
    let red = TestImages.solid(red: 1, green: 0, blue: 0)
    let green = TestImages.solid(red: 0, green: 1, blue: 0)
    let blue = TestImages.solid(red: 0, green: 0, blue: 1)

    /// The icon macOS hands out for `url`, drawn in the given appearance.
    func shownColor(_ url: URL, _ appearance: NSAppearance.Name) -> Dominant {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        var result = Dominant.other
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: 128, height: 128))
            NSGraphicsContext.restoreGraphicsState()
            result = TestImages.dominant(rep.colorAt(x: 64, y: 64)!.usingColorSpace(.sRGB)!)
        }
        return result
    }

    func sampleApp(_ folder: TempFolder) throws -> TestApp {
        try TestApp.make(iconIcns: IcnsBuilder.build(light: green, dark: green), in: folder.url)
    }

    @Test func appliedIconSwitchesWithAppearance() throws {
        let folder = try TempFolder()
        let app = try sampleApp(folder)

        _ = try CustomIconWriter.apply(icns: IcnsBuilder.build(light: red, dark: blue), to: app.url)

        #expect(shownColor(app.url, .aqua) == .red)
        #expect(shownColor(app.url, .darkAqua) == .blue)
        #expect(CustomIconWriter.hasCustomIcon(app.url))
    }

    @Test func revertWithoutPreviousRestoresAppIcon() throws {
        let folder = try TempFolder()
        let app = try sampleApp(folder)

        let previous = try CustomIconWriter.apply(icns: IcnsBuilder.build(light: red, dark: blue), to: app.url)
        #expect(previous == nil)
        try CustomIconWriter.revert(app.url, restoring: previous)

        #expect(!CustomIconWriter.hasCustomIcon(app.url))
        #expect(!FileManager.default.fileExists(atPath: app.url.appendingPathComponent("Icon\r").path))
        #expect(shownColor(app.url, .darkAqua) == .green)
    }

    @Test func revertRestoresUsersEarlierCustomIcon() throws {
        let folder = try TempFolder()
        let app = try sampleApp(folder)
        // The user's own custom icon: blue in both appearances.
        _ = try CustomIconWriter.apply(icns: IcnsBuilder.build(light: blue, dark: blue), to: app.url)

        let previous = try CustomIconWriter.apply(icns: IcnsBuilder.build(light: red, dark: red), to: app.url)
        #expect(previous != nil)
        #expect(shownColor(app.url, .aqua) == .red)
        #expect(CustomIconWriter.isLampblackIcon(app.url))

        try CustomIconWriter.revert(app.url, restoring: previous)
        #expect(CustomIconWriter.hasCustomIcon(app.url))
        #expect(shownColor(app.url, .aqua) == .blue)
        // The restored icon is the user's, not Lampblack's.
        #expect(!CustomIconWriter.isLampblackIcon(app.url))
    }

    @Test func appBundleContentsAreUntouched() throws {
        let folder = try TempFolder()
        let app = try sampleApp(folder)
        let contents = app.url.appendingPathComponent("Contents")
        let before = try FileManager.default.subpathsOfDirectory(atPath: contents.path).sorted()

        _ = try CustomIconWriter.apply(icns: IcnsBuilder.build(light: red, dark: blue), to: app.url)

        #expect(try FileManager.default.subpathsOfDirectory(atPath: contents.path).sorted() == before)
    }

    @Test func smallerIconFullyReplacesALargerOne() throws {
        let folder = try TempFolder()
        let app = try sampleApp(folder)
        _ = try CustomIconWriter.apply(icns: Data(repeating: 7, count: 500_000), to: app.url)

        let small = try IcnsBuilder.build(light: red, dark: blue)
        _ = try CustomIconWriter.apply(icns: small, to: app.url)

        let fork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app.url).path, CustomIconWriter.resourceForkAttr)
        #expect(fork == CustomIconWriter.resourceFork(icns: small))
    }
}
