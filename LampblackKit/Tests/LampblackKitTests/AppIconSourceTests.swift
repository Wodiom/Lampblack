import Foundation
import Testing
@testable import LampblackKit

@Suite(.serialized) struct AppIconSourceTests {
    @Test func loadsOriginalIcnsEvenWithCustomIconSet() throws {
        let folder = try TempFolder()
        let green = TestImages.solid(red: 0, green: 1, blue: 0)
        let app = try TestApp.make(iconIcns: IcnsBuilder.build(light: green, dark: green), in: folder.url)
        try CustomIconWriter.apply(icns: IcnsBuilder.build(light: TestImages.solid(red: 1, green: 0, blue: 0),
                                                           dark: TestImages.solid(red: 0, green: 0, blue: 1)), to: app.url)

        let image = try AppIconSource.originalLightIcon(of: app.url)

        #expect(image.width == 1024)
        #expect(TestImages.centerColor(of: image) == .green)
    }

    @Test func loadsAssetCatalogIcon() throws {
        // Calculator ships its icon only in Assets.car.
        let image = try AppIconSource.originalLightIcon(of: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        #expect(image.width == 1024)
    }

    @Test func followsWrappedBundleOfiPhoneApps() throws {
        // iPhone and iPad apps on a Mac: Game.app/WrappedBundle -> Wrapper/Game.app
        let folder = try TempFolder()
        let outer = folder.url.appendingPathComponent("Game.app")
        let wrapper = outer.appendingPathComponent("Wrapper")
        try FileManager.default.createDirectory(at: wrapper, withIntermediateDirectories: true)
        let green = TestImages.solid(red: 0, green: 1, blue: 0)
        _ = try TestApp.make(iconIcns: IcnsBuilder.build(light: green, dark: green), in: wrapper, name: "Game")
        try FileManager.default.createSymbolicLink(atPath: outer.appendingPathComponent("WrappedBundle").path,
                                                   withDestinationPath: "Wrapper/Game.app")

        let image = try AppIconSource.originalLightIcon(of: outer)

        #expect(TestImages.centerColor(of: image) == .green)
    }

    @Test func customIconSourceReadsResourceFork() throws {
        let folder = try TempFolder()
        let green = TestImages.solid(red: 0, green: 1, blue: 0)
        let app = try TestApp.make(iconIcns: IcnsBuilder.build(light: green, dark: green), in: folder.url)
        try CustomIconWriter.apply(icns: IcnsBuilder.build(light: TestImages.solid(red: 1, green: 0, blue: 0),
                                                           dark: TestImages.solid(red: 0, green: 0, blue: 1)), to: app.url)

        let image = try AppIconSource.customLightIcon(of: app.url)

        #expect(TestImages.centerColor(of: image) == .red)
    }
}
