import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import LampblackKit

/// Asset catalogs compiled with Xcode's actool, so tests use catalogs laid out exactly like shipped apps.
enum Catalog {
    static let actoolAvailable = (try? run("/usr/bin/xcrun", ["-f", "actool"])) != nil

    /// An Icon Composer icon: macOS gets Light, Dark and tinted versions.
    static func composerIcon(named name: String, logo: CGImage, in folder: URL) throws -> URL {
        let icon = folder.appendingPathComponent("\(name).icon")
        try FileManager.default.createDirectory(at: icon.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try png(logo).write(to: icon.appendingPathComponent("Assets/logo.png"))
        let json = #"{"groups":[{"layers":[{"image-name":"logo.png","name":"logo"}]}],"supported-platforms":{"squares":["macOS"]}}"#
        try Data(json.utf8).write(to: icon.appendingPathComponent("icon.json"))
        return icon
    }

    /// A classic app icon set: one image, no dark version.
    static func iconSet(named name: String, image: CGImage, in folder: URL) throws -> URL {
        let assets = folder.appendingPathComponent("Icons.xcassets")
        let set = assets.appendingPathComponent("\(name).appiconset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        try png(image).write(to: set.appendingPathComponent("icon.png"))
        try Data(#"{"images":[{"filename":"icon.png","idiom":"mac","scale":"2x","size":"512x512"}],"info":{"author":"xcode","version":1}}"#.utf8)
            .write(to: set.appendingPathComponent("Contents.json"))
        try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to: assets.appendingPathComponent("Contents.json"))
        return assets
    }

    /// Compiles `source` into the app's Assets.car and names the icon in its Info.plist.
    static func install(_ source: URL, iconName: String, into app: URL) throws {
        let resources = app.appendingPathComponent("Contents/Resources")
        let scratch = source.deletingLastPathComponent().appendingPathComponent("actool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        _ = try run("/usr/bin/xcrun", ["actool", source.path, "--compile", scratch.path, "--platform", "macosx",
                                       "--minimum-deployment-target", "26.0", "--app-icon", iconName,
                                       "--output-partial-info-plist", scratch.appendingPathComponent("p.plist").path])
        try FileManager.default.copyItem(at: scratch.appendingPathComponent("Assets.car"), to: resources.appendingPathComponent("Assets.car"))
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        var plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as! [String: Any]
        plist["CFBundleIconName"] = iconName
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: plistURL)
    }

    static func setBundleIdentifier(_ id: String, of app: URL) throws {
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        var plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as! [String: Any]
        plist["CFBundleIdentifier"] = id
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: plistURL)
    }

    static func png(_ image: CGImage) -> Data {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        return String(decoding: data, as: UTF8.self)
    }
}

@Suite(.serialized) struct ScannerTests {
    static let red = TestImages.solid(red: 1, green: 0, blue: 0)
    static let green = TestImages.solid(red: 0, green: 1, blue: 0)

    /// A logo on a white plate: macOS darkens these itself in Dark, as it does Slack and Visual Studio Code.
    static let plateIcon = SyntheticIcon.make(plate: SyntheticIcon.white) { ctx in
        SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1))
    }
    /// A shape with no plate: macOS already sets it on its dark plate.
    static let freeShape = SyntheticIcon.make(plate: nil) { ctx in
        SyntheticIcon.disc(ctx, CGColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1), radius: 400)
    }

    static func app(_ name: String, icon: CGImage, in folder: URL) throws -> URL {
        try TestApp.make(iconIcns: lightOnlyIcns(icon), in: folder, name: name).url
    }

    /// An icns with no dark set, like most apps ship.
    static func lightOnlyIcns(_ image: CGImage) throws -> Data {
        var body = Data()
        for (type, pixels) in IcnsBuilder.sizeTypes {
            let png = try IcnsBuilder.pngData(IcnsBuilder.scaled(image, to: pixels))
            body.append(Data(type.utf8))
            body.appendUInt32(UInt32(png.count + 8))
            body.append(png)
        }
        var file = Data("icns".utf8)
        file.appendUInt32(UInt32(body.count + 8))
        file.append(body)
        return file
    }

    @Test func icnsWithItsOwnDarkSetCountsAsNativeDark() throws {
        let temp = try TempFolder()
        let app = try TestApp.make(iconIcns: IcnsBuilder.build(light: Self.plateIcon, dark: Self.green), in: temp.url).url
        #expect(try NativeDarkDetector.hasDarkIcon(app))
    }

    @Test(.enabled(if: Catalog.actoolAvailable)) func iconComposerIconCountsAsNativeDark() throws {
        let temp = try TempFolder()
        let app = try Self.app("Composer", icon: Self.plateIcon, in: temp.url)
        try Catalog.install(Catalog.composerIcon(named: "AppIcon", logo: Self.red, in: temp.url), iconName: "AppIcon", into: app)
        #expect(try NativeDarkDetector.hasDarkIcon(app))
    }

    @Test(.enabled(if: Catalog.actoolAvailable)) func catalogIconWithoutDarkVersionIsNotNativeDark() throws {
        let temp = try TempFolder()
        let app = try Self.app("Classic", icon: Self.plateIcon, in: temp.url)
        try Catalog.install(Catalog.iconSet(named: "AppIcon", image: Self.green, in: temp.url), iconName: "AppIcon", into: app)
        #expect(try !NativeDarkDetector.hasDarkIcon(app))
    }

    @Test func icnsOnlyAppIsNotNativeDark() throws {
        let temp = try TempFolder()
        #expect(try !NativeDarkDetector.hasDarkIcon(try Self.app("Plain", icon: Self.plateIcon, in: temp.url)))
    }

    /// macOS 26 and later give icons like Slack's and Visual Studio Code's a dark version of their
    /// own, so they may not be listed as needing one. Icons it leaves as they are, such as a
    /// full-bleed square, still need one.
    @Test func appsMacOSDarkensItselfAreAlreadyFine() throws {
        let temp = try TempFolder()
        let folder = temp.url.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let darkened = try Self.app("Darkened", icon: Self.plateIcon, in: folder)
        let square = try Self.app("Square", icon: Self.red, in: temp.url)
        // Black on white, like Ollama: macOS darkens the plate and the logo stays black on it.
        let blackLogo = try Self.app("Black Logo", icon: SyntheticIcon.make(plate: SyntheticIcon.white) {
            SyntheticIcon.disc($0, SyntheticIcon.black)
        }, in: temp.url)

        #expect(SystemDarkening.darkensIcon(of: darkened) == true)
        #expect(SystemDarkening.darkensIcon(of: square) == false)
        #expect(SystemDarkening.darkensIcon(of: blackLogo) == false)
        let results = try Scanner(plate: { DarkGeneratorTests.plate }).scan(folders: [folder])
        #expect(results.map(\.status) == [.alreadyFine])
    }

    /// Like Hytale's shield or Notion's N: a light logo inside a thick black outline. In Dark the
    /// outline merges into the dark plate but the logo stays readable, so macOS's version counts.
    @Test func lightLogoInADarkOutlineCountsAsDarkened() throws {
        let temp = try TempFolder()
        let outlined = try Self.app("Outlined", icon: SyntheticIcon.make(plate: SyntheticIcon.white) {
            SyntheticIcon.disc($0, SyntheticIcon.black, radius: 330)
            SyntheticIcon.disc($0, CGColor(srgbRed: 0.55, green: 0.75, blue: 1, alpha: 1), radius: 180)
        }, in: temp.url)
        #expect(SystemDarkening.darkensIcon(of: outlined) == true)
    }

    /// macOS shows the catalog icon when an app ships both, even if its icns is something else.
    @Test(.enabled(if: Catalog.actoolAvailable)) func lightIconComesFromTheCatalogWhenThereIsOne() throws {
        let temp = try TempFolder()
        let app = try Self.app("Both", icon: Self.red, in: temp.url)
        try Catalog.install(Catalog.iconSet(named: "AppIcon", image: Self.green, in: temp.url), iconName: "AppIcon", into: app)
        #expect(TestImages.centerColor(of: try AppIconSource.originalLightIcon(of: app)) == .green)
    }

    @Test(.enabled(if: Catalog.actoolAvailable)) func scanSortsAppsIntoGroups() throws {
        let temp = try TempFolder()
        let folder = temp.url.appendingPathComponent("Applications")
        let vendor = folder.appendingPathComponent("Vendor")
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)

        let native = try Self.app("Native", icon: Self.plateIcon, in: folder)
        try Catalog.install(Catalog.composerIcon(named: "AppIcon", logo: Self.red, in: temp.url), iconName: "AppIcon", into: native)
        _ = try Self.app("Needs", icon: Self.plateIcon, in: folder)
        _ = try Self.app("Nested", icon: Self.plateIcon, in: vendor)
        _ = try Self.app("Darkened", icon: Self.plateIcon, in: folder)
        _ = try Self.app("Free", icon: Self.freeShape, in: folder)
        let custom = try Self.app("Custom", icon: Self.plateIcon, in: folder)
        NSWorkspace.shared.setIcon(NSImage(cgImage: Self.green, size: NSSize(width: 512, height: 512)), forFile: custom.path)
        let applied = try Self.app("Applied", icon: Self.plateIcon, in: folder)
        try CustomIconWriter.apply(icns: IcnsBuilder.build(light: Self.plateIcon, dark: Self.green), to: applied)
        let system = try Self.app("System", icon: Self.plateIcon, in: folder)
        try Catalog.setBundleIdentifier("com.apple.lampblack-test", of: system)

        let results = try Scanner(plate: { DarkGeneratorTests.plate }, systemDarkens: { $0.lastPathComponent == "Darkened.app" })
            .scan(folders: [folder])
        let status = Dictionary(uniqueKeysWithValues: results.map { ($0.url.deletingPathExtension().lastPathComponent, $0.status) })
        #expect(status == [
            "Native": .nativeDark, "Needs": .needsDark, "Nested": .needsDark, "Darkened": .alreadyFine, "Free": .needsDark,
            "Custom": .hasCustomIcon, "Applied": .applied,
        ])
        #expect(results.first { $0.status == .needsDark }?.preview != nil)
        // A shape macOS leaves light gets a dark icon, but only after the user has looked at it.
        #expect(results.first { $0.url.lastPathComponent == "Free.app" }?.needsReview == DarkIcon.noPlate)
    }

    /// A scan with nothing changed reuses the last one without generating; an app whose icon file
    /// an update replaced is looked at again, including what macOS now draws for it.
    @Test func cachedScanRedoesOnlyChangedApps() throws {
        let temp = try TempFolder()
        let folder = temp.url.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let needs = try Self.app("Needs", icon: Self.plateIcon, in: folder)
        _ = try Self.app("Free", icon: Self.freeShape, in: folder)
        let cache = ScanCache(file: temp.url.appendingPathComponent("scan.plist"))
        let plateAsked = Counter()
        let darkened = Names()
        darkened.insert("Free.app")
        let scanner = Scanner(cache: cache, plate: {
            plateAsked.add()
            return DarkGeneratorTests.plate
        }, systemDarkens: { darkened.contains($0.lastPathComponent) })
        func status() throws -> [String: AppStatus] {
            Dictionary(uniqueKeysWithValues: try scanner.scan(folders: [folder]).map { ($0.url.deletingPathExtension().lastPathComponent, $0.status) })
        }

        #expect(try status() == ["Needs": .needsDark, "Free": .alreadyFine])
        #expect(plateAsked.value == 1)

        let cached = try scanner.scan(folders: [folder])
        #expect(plateAsked.value == 1)
        #expect(cached.first { $0.status == .needsDark }?.preview?.width == Scanner.previewPixels)

        // An update whose new icon macOS darkens itself.
        let icns = needs.appendingPathComponent("Contents/Resources/AppIcon.icns")
        try FileManager.default.removeItem(at: icns)
        try Self.lightOnlyIcns(Self.green).write(to: icns)
        darkened.insert("Needs.app")
        #expect(try status() == ["Needs": .alreadyFine, "Free": .alreadyFine])
        #expect(plateAsked.value == 1)
    }
}

final class Names: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String> = []
    func insert(_ name: String) { lock.withLock { _ = names.insert(name) } }
    func contains(_ name: String) -> Bool { lock.withLock { names.contains(name) } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}
