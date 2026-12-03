import AppKit
import CoreGraphics
import Foundation
import ImageIO

public enum PlateCaptureError: Error, Equatable {
    case hostSetupFailed(String)
    case renderFailed(Int)
    /// macOS kept drawing the plate host's icon as nothing.
    case emptyRender
}

/// The plate macOS draws behind app icons, dark in Dark mode and light otherwise, at each pixel size.
public struct Plate: Sendable {
    let images: [Int: CGImage]

    public func image(pixels: Int) -> CGImage? { images[pixels] }
    public var sizes: [Int] { images.keys.sorted() }
}

/// Gets the plate from the running system instead of drawing one, so it is exact on every
/// macOS version. It builds a throwaway app whose icon is fully transparent and asks macOS
/// to draw that app's icon in Dark: what comes back is the bare plate.
///
/// The host needs a real executable, or macOS adds a "can't open" badge on top.
public enum PlateCapture {
    public static let defaultSizes = IcnsBuilder.sizeTypes.map(\.pixels).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }

    /// Captures attempted before giving up, each with a fresh host.
    static let attempts = 3
    /// How long one size may take to arrive. Icon Services renders sizes in the background, and
    /// drawing one before it's ready gives a blank image, more often under load.
    static let sizeTimeout: TimeInterval = 3

    /// `dark` picks the plate macOS draws in Dark mode; otherwise the light one.
    public static func capture(sizes: [Int] = defaultSizes, dark: Bool = true) throws -> Plate {
        for _ in 1...attempts {
            if let plate = try captureOnce(sizes: sizes, dark: dark) { return plate }
        }
        throw PlateCaptureError.emptyRender
    }

    /// The plate saved in `folder` when it was captured on this macOS build with this icon style,
    /// otherwise a fresh capture, saved there. Capturing takes about a second.
    public static func cached(in folder: URL, dark: Bool = true) throws -> Plate {
        let file = folder.appendingPathComponent(dark ? "plate.plist" : "plate-light.plist")
        let key = systemKey
        if let data = try? Data(contentsOf: file),
           let stored = try? PropertyListDecoder().decode(StoredPlate.self, from: data),
           stored.key == key, let plate = stored.plate() {
            return plate
        }
        let plate = try capture(dark: dark)
        if let stored = try? StoredPlate(key: key, plate: plate) {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            if let data = try? encoder.encode(stored) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
        return plate
    }

    /// What the plate depends on: the macOS build, and the icon style family (Default/Dark share
    /// one plate; Clear and Tinted may not). Light, Dark and Automatic are suffixes of one family.
    public static var systemKey: String {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var build = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &build, &size, nil, 0)
        var style = UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme") ?? "Regular"
        for suffix in ["Light", "Dark", "Automatic"] where style.hasSuffix(suffix) {
            style.removeLast(suffix.count)
        }
        return "\(String(cString: build))|\(style.isEmpty ? "Regular" : style)"
    }

    private struct StoredPlate: Codable {
        struct Size: Codable {
            let pixels: Int
            let png: Data
        }
        let key: String
        let sizes: [Size]

        init(key: String, plate: Plate) throws {
            self.key = key
            sizes = try plate.images.map { Size(pixels: $0.key, png: try IcnsBuilder.pngData($0.value)) }
        }

        func plate() -> Plate? {
            var images: [Int: CGImage] = [:]
            for size in sizes {
                guard let source = CGImageSourceCreateWithData(size.png as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
                else { return nil }
                images[size.pixels] = image
            }
            return images.isEmpty ? nil : Plate(images: images)
        }
    }

    /// nil when some size never came back with an opaque middle.
    private static func captureOnce(sizes: [Int], dark: Bool) throws -> Plate? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lampblack-plate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = try makeHost(in: folder)

        let icon = NSWorkspace.shared.icon(forFile: host.path)
        var images: [Int: CGImage] = [:]
        for pixels in sizes {
            let deadline = Date().addingTimeInterval(sizeTimeout)
            while images[pixels] == nil {
                // NSImage draws in the icon style, which may be Dark even in a Light drawing
                // appearance; Icon Services can be asked for Light directly.
                if !dark {
                    guard let image = SystemDarkening.lightIcon(of: host, pixels: pixels), isOpaqueInTheMiddle(image) else { return nil }
                    images[pixels] = image
                    continue
                }
                guard let image = render(icon, pixels: pixels) else { throw PlateCaptureError.renderFailed(pixels) }
                if isOpaqueInTheMiddle(image) {
                    images[pixels] = image
                } else if Date() < deadline {
                    // Let Icon Services deliver the rendered size.
                    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                } else {
                    return nil
                }
            }
        }
        return Plate(images: images)
    }

    private static func isOpaqueInTheMiddle(_ image: CGImage) -> Bool {
        guard let middle = image.cropping(to: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)),
              let pixel = try? Bitmap(middle)
        else { return false }
        return pixel.alpha(0, 0) > 0.99
    }

    static func render(_ icon: NSImage, pixels: Int) -> CGImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            NSGraphicsContext.restoreGraphicsState()
        }
        // rep.cgImage shares the rep's buffer, which can be freed while the plate is still
        // in use. Draw it into a context the image owns.
        guard let shared = rep.cgImage,
              let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(shared, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return ctx.makeImage()
    }

    private static func makeHost(in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("PlateHost.app")
        let contents = app.appendingPathComponent("Contents")
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
            try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/PlateHost"))
            let clear = try transparentImage()
            try IcnsBuilder.build(light: clear, dark: clear).write(to: contents.appendingPathComponent("Resources/AppIcon.icns"))
            let plist: [String: Any] = [
                "CFBundleIdentifier": "com.wodiom.lampblack.platehost.\(UUID().uuidString)",
                "CFBundleExecutable": "PlateHost",
                "CFBundleIconFile": "AppIcon",
                "CFBundlePackageType": "APPL",
            ]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        } catch {
            throw PlateCaptureError.hostSetupFailed("\(error)")
        }
        return app
    }

    private static func transparentImage() throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = ctx.makeImage()
        else { throw PlateCaptureError.hostSetupFailed("transparent image") }
        return image
    }
}
