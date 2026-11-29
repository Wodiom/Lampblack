import AppKit
import LampblackKit
import Foundation

/// Fake apps that cover each case the scanner and helper handle, so apply, revert and update can be
/// tried without touching real apps. Each decoy is a launchable bundle with a fixed bundle ID.
enum Decoys {
    static let size = 1024
    /// The macOS icon grid: an 824 pt plate centred on the 1024 canvas.
    static let plateRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    static let plateRadius: CGFloat = 185

    struct Decoy {
        let name: String
        let expected: String
        let build: (URL) throws -> Void
    }

    static var all: [Decoy] {
        [
            Decoy(name: "Decoy Paper", expected: "Needs a dark icon") { app in
                try writeBundle(app, icns: icns(paperIcon(logo: .systemBlue)))
            },
            Decoy(name: "Decoy Sunrise", expected: "Needs a dark icon") { app in
                try writeBundle(app, icns: icns(sunriseIcon()))
            },
            Decoy(name: "Decoy Catalog", expected: "Needs a dark icon (icon in Assets.car)") { app in
                try writeCatalogBundle(app, icon: catalogIcon())
            },
            Decoy(name: "Decoy Native Dark", expected: "Has its own dark icon") { app in
                try writeBundle(app, icns: IcnsBuilder.build(light: paperIcon(logo: .systemTeal), dark: darkPlateIcon()))
            },
            Decoy(name: "Decoy Shape", expected: "Already fine") { app in
                try writeBundle(app, icns: icns(shapeIcon()))
            },
            Decoy(name: "Decoy Custom", expected: "Has your custom icon") { app in
                try writeBundle(app, icns: icns(paperIcon(logo: .systemRed)))
                try CustomIconWriter.apply(icns: icns(shapeIcon(color: .systemOrange)), to: app)
                // The writer marks icons as Lampblack's; this one stands in for the user's own.
                _ = removexattr(app.appendingPathComponent("Icon\r").path, "com.magicelklabs.lampblack", 0)
            },
            Decoy(name: "Decoy Broken", expected: "Couldn't read") { app in
                try writeBundle(app, icns: Data("not an icon".utf8))
            },
        ]
    }

    static func make(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for decoy in all {
            let app = folder.appendingPathComponent("\(decoy.name).app")
            try? FileManager.default.removeItem(at: app)
            try decoy.build(app)
            print("\(decoy.name)  (\(decoy.expected))")
        }
        print("wrote \(all.count) decoys to \(folder.path)")
    }

    /// Replaces the bundle with a new copy the way an updater does (a fresh folder swapped in, so the
    /// custom icon goes away). With `newIcon`, the update also changes the app's light icon.
    static func update(_ app: URL, newIcon: Bool) throws {
        let fm = FileManager.default
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        guard var plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as? [String: Any],
              (plist["CFBundleIdentifier"] as? String)?.hasPrefix(bundlePrefix) == true
        else { throw DecoyError("\(app.path) isn't a decoy") }

        let staging = fm.temporaryDirectory.appendingPathComponent("lampblack-update-\(UUID().uuidString)/\(app.lastPathComponent)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.copyItem(at: app.appendingPathComponent("Contents"), to: staging.appendingPathComponent("Contents"))
        let version = Int(plist["CFBundleVersion"] as? String ?? "1") ?? 1
        plist["CFBundleVersion"] = "\(version + 1)"
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: staging.appendingPathComponent("Contents/Info.plist"))
        if newIcon {
            guard plist["CFBundleIconName"] == nil else { throw DecoyError("--new-icon works on decoys with an icns icon only") }
            let hues: [NSColor] = [.systemGreen, .systemPurple, .systemPink, .systemIndigo]
            try icns(paperIcon(logo: hues[version % hues.count]))
                .write(to: staging.appendingPathComponent("Contents/Resources/AppIcon.icns"))
        }
        // Delete then move, as a drag-and-drop install or an updater does. replaceItemAt would
        // carry the old bundle's Icon\r over, which no real update does.
        try fm.removeItem(at: app)
        try fm.moveItem(at: staging, to: app)
        try? fm.removeItem(at: staging.deletingLastPathComponent())
        print("updated \(app.lastPathComponent) to version \(version + 1)\(newIcon ? " with a new icon" : "")")
    }

    struct DecoyError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static let bundlePrefix = "com.magicelklabs.lampblack.decoy."

    // MARK: Bundles

    static func writeBundle(_ app: URL, icns: Data, extra: [String: Any] = ["CFBundleIconFile": "AppIcon"]) throws {
        let contents = try skeleton(app)
        try icns.write(to: contents.appendingPathComponent("Resources/AppIcon.icns"))
        try writeInfo(app, extra: extra)
    }

    static func writeCatalogBundle(_ app: URL, icon: CGImage) throws {
        let fm = FileManager.default
        let contents = try skeleton(app)
        let work = fm.temporaryDirectory.appendingPathComponent("lampblack-decoy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        let set = work.appendingPathComponent("Assets.xcassets/AppIcon.appiconset")
        try fm.createDirectory(at: set, withIntermediateDirectories: true)
        var images: [[String: String]] = []
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let file = "icon_\(points)@\(scale)x.png"
                let rep = NSBitmapImageRep(cgImage: try scaled(icon, to: points * scale))
                try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(file))
                images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": file])
            }
        }
        let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
        try JSONSerialization.data(withJSONObject: json).write(to: set.appendingPathComponent("Contents.json"))

        let actool = Process()
        actool.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        actool.arguments = ["actool", "--compile", contents.appendingPathComponent("Resources").path, "--platform", "macosx",
                            "--minimum-deployment-target", "26.0", "--app-icon", "AppIcon",
                            "--output-partial-info-plist", work.appendingPathComponent("partial.plist").path,
                            work.appendingPathComponent("Assets.xcassets").path]
        actool.standardOutput = FileHandle.nullDevice
        try actool.run()
        actool.waitUntilExit()
        guard actool.terminationStatus == 0 else { throw DecoyError("actool failed; is Xcode installed?") }
        try writeInfo(app, extra: ["CFBundleIconName": "AppIcon", "CFBundleIconFile": "AppIcon"])
    }

    private static func skeleton(_ app: URL) throws -> URL {
        let contents = app.appendingPathComponent("Contents")
        let fm = FileManager.default
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let name = app.deletingPathExtension().lastPathComponent
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/\(name)"))
        return contents
    }

    private static func writeInfo(_ app: URL, extra: [String: Any]) throws {
        let name = app.deletingPathExtension().lastPathComponent
        let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
        var plist: [String: Any] = [
            "CFBundleIdentifier": bundlePrefix + slug,
            "CFBundleName": name,
            "CFBundleExecutable": name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "26.0",
        ]
        plist.merge(extra) { $1 }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
    }

    // MARK: Icons

    static func icns(_ image: CGImage) throws -> Data { try IcnsBuilder.build(light: image) }

    static func paperIcon(logo: NSColor) -> CGImage {
        draw { ctx in
            plate(ctx, fill: .white)
            ctx.setFillColor(logo.cgColor)
            ctx.fillEllipse(in: CGRect(x: 312, y: 312, width: 400, height: 400))
        }
    }

    static func sunriseIcon() -> CGImage {
        draw { ctx in
            ctx.saveGState()
            ctx.addPath(platePath())
            ctx.clip()
            let colors = [NSColor.systemOrange.cgColor, NSColor.systemPink.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
            ctx.restoreGState()
            ctx.setFillColor(.white)
            ctx.move(to: CGPoint(x: 512, y: 740))
            ctx.addLine(to: CGPoint(x: 300, y: 330))
            ctx.addLine(to: CGPoint(x: 724, y: 330))
            ctx.closePath()
            ctx.fillPath()
        }
    }

    static func catalogIcon() -> CGImage {
        draw { ctx in
            plate(ctx, fill: NSColor(srgbRed: 0.85, green: 0.95, blue: 0.86, alpha: 1).cgColor)
            ctx.setStrokeColor(NSColor(srgbRed: 0.1, green: 0.45, blue: 0.2, alpha: 1).cgColor)
            ctx.setLineWidth(70)
            ctx.strokeEllipse(in: CGRect(x: 322, y: 322, width: 380, height: 380))
        }
    }

    static func darkPlateIcon() -> CGImage {
        draw { ctx in
            plate(ctx, fill: NSColor(white: 0.12, alpha: 1).cgColor)
            ctx.setFillColor(NSColor.systemTeal.cgColor)
            ctx.fillEllipse(in: CGRect(x: 312, y: 312, width: 400, height: 400))
        }
    }

    static func shapeIcon(color: NSColor = .systemPurple) -> CGImage {
        draw { ctx in
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: 140, y: 140, width: 744, height: 744))
            ctx.setFillColor(.white)
            ctx.fillEllipse(in: CGRect(x: 412, y: 412, width: 200, height: 200))
        }
    }

    private static func platePath() -> CGPath {
        CGPath(roundedRect: plateRect, cornerWidth: plateRadius, cornerHeight: plateRadius, transform: nil)
    }

    private static func plate(_ ctx: CGContext, fill: CGColor) {
        ctx.setFillColor(fill)
        ctx.addPath(platePath())
        ctx.fillPath()
    }

    private static func draw(_ body: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        body(ctx)
        return ctx.makeImage()!
    }

    private static func scaled(_ image: CGImage, to pixels: Int) throws -> CGImage {
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return ctx.makeImage()!
    }
}
