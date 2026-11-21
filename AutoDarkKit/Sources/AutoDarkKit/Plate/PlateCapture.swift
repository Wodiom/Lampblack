import AppKit
import CoreGraphics
import Foundation

public enum PlateCaptureError: Error, Equatable {
    case hostSetupFailed(String)
    case renderFailed(Int)
    /// macOS kept drawing the plate host's icon as nothing.
    case emptyRender
}

/// The dark plate macOS draws behind app icons in Dark mode, at each pixel size.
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

    /// Captures attempted before giving up. Under load, a freshly created bundle's icon now and
    /// then draws as nothing; a new host on the next try draws fine.
    static let attempts = 5

    public static func capture(sizes: [Int] = defaultSizes) throws -> Plate {
        for attempt in 1...attempts {
            if let plate = try captureOnce(sizes: sizes) { return plate }
            if attempt < attempts { Thread.sleep(forTimeInterval: 0.1 * Double(attempt)) }
        }
        throw PlateCaptureError.emptyRender
    }

    /// nil when any size came back without an opaque middle.
    private static func captureOnce(sizes: [Int]) throws -> Plate? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("autodark-plate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = try makeHost(in: folder)

        let icon = NSWorkspace.shared.icon(forFile: host.path)
        var images: [Int: CGImage] = [:]
        for pixels in sizes {
            guard let image = render(icon, pixels: pixels) else { throw PlateCaptureError.renderFailed(pixels) }
            guard isOpaqueInTheMiddle(image) else { return nil }
            images[pixels] = image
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
                "CFBundleIdentifier": "com.magicelklabs.autodark.platehost.\(UUID().uuidString)",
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
