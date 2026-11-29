import AppKit
import CoreGraphics
import CryptoKit
import Foundation

public enum AppIconSourceError: Error, Equatable {
    case noIcon(String)
    case renderFailed
}

/// Where Lampblack gets the light icon it builds a dark version from.
public enum AppIconSource {
    public static let sourcePixels = 1024

    /// The icon the developer shipped, ignoring any custom icon on the bundle. Like macOS, it
    /// prefers the `CFBundleIconName` asset (drawn in Light) when the app has an asset catalog,
    /// and otherwise reads the `CFBundleIconFile` icns.
    /// iPhone and iPad apps are read from the bundle their `WrappedBundle` link points to.
    public static func originalLightIcon(of app: URL) throws -> CGImage {
        let wrapped = wrappedBundle(of: app)
        guard let bundle = Bundle(url: wrapped ?? app) else { throw AppIconSourceError.noIcon(app.path) }
        if AssetCatalog.url(in: bundle) != nil, let name = AssetCatalog.iconName(of: bundle),
           let image = bundle.image(forResource: name) {
            return try render(image)
        }
        if let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = bundle.url(forResource: (file as NSString).deletingPathExtension, withExtension: "icns") {
            if let image = try? IcnsFile(data: Data(contentsOf: url)).largestImage() {
                return try IcnsBuilder.scaled(image, to: sourcePixels)
            }
            // Old icns files hold only run-length entries (is32, il32, it32), which ImageIO
            // can't read one by one but NSImage can.
            if let image = NSImage(contentsOf: url) { return try render(image) }
        }
        // iOS bundles name their icon under CFBundleIcons in ways AppKit can't load, and asking
        // for the inner bundle's icon gets a "can't open" badge. The outer app's icon is right,
        // as long as it has no custom icon (custom icons go through customLightIcon).
        if wrapped != nil, !CustomIconWriter.hasCustomIcon(app) { return try render(NSWorkspace.shared.icon(forFile: app.path)) }
        throw AppIconSourceError.noIcon(app.path)
    }

    /// A hash of the file macOS reads the app's light icon from (its asset catalog or icns, or the
    /// Info.plist for iPhone apps without one). It changes whenever the light icon may have changed.
    public static func fingerprint(of app: URL) throws -> String {
        let wrapped = wrappedBundle(of: app)
        guard let bundle = Bundle(url: wrapped ?? app) else { throw AppIconSourceError.noIcon(app.path) }
        var source: URL?
        var name = ""
        if let car = AssetCatalog.url(in: bundle), let icon = AssetCatalog.iconName(of: bundle) {
            source = car
            name = icon
        } else if let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String {
            source = bundle.url(forResource: (file as NSString).deletingPathExtension, withExtension: "icns")
        }
        if source == nil, wrapped != nil { source = bundle.bundleURL.appendingPathComponent("Info.plist") }
        guard let source, let data = try? Data(contentsOf: source) else { throw AppIconSourceError.noIcon(app.path) }
        var hash = SHA256()
        hash.update(data: Data(name.utf8))
        hash.update(data: data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func wrappedBundle(of app: URL) -> URL? {
        let link = app.appendingPathComponent("WrappedBundle")
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
        return (target.hasPrefix("/") ? URL(fileURLWithPath: target) : app.appendingPathComponent(target)).standardizedFileURL
    }

    /// The light image of a custom icon already on the bundle (one the user set, not Lampblack).
    public static func customLightIcon(of app: URL) throws -> CGImage {
        let fork = try CustomIconWriter.getXattr(CustomIconWriter.iconFile(app).path, CustomIconWriter.resourceForkAttr)
        guard let image = try IcnsFile(data: CustomIconWriter.icns(fromResourceFork: fork)).largestImage() else {
            throw AppIconSourceError.noIcon(app.path)
        }
        return try IcnsBuilder.scaled(image, to: sourcePixels)
    }

    static func render(_ image: NSImage) throws -> CGImage {
        var result: CGImage?
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            var rect = CGRect(x: 0, y: 0, width: sourcePixels, height: sourcePixels)
            let hints: [NSImageRep.HintKey: Any] = [.ctm: NSAffineTransform()]
            result = image.cgImage(forProposedRect: &rect, context: nil, hints: hints)
        }
        guard let result else { throw AppIconSourceError.renderFailed }
        return try IcnsBuilder.scaled(result, to: sourcePixels)
    }
}
