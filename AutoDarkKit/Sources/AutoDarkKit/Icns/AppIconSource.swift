import AppKit
import CoreGraphics
import Foundation

public enum AppIconSourceError: Error, Equatable {
    case noIcon(String)
    case renderFailed
}

/// Where AutoDark gets the light icon it builds a dark version from.
public enum AppIconSource {
    public static let sourcePixels = 1024

    /// The icon the developer shipped, ignoring any custom icon on the bundle:
    /// the `CFBundleIconFile` icns, or else the `CFBundleIconName` asset drawn in Light.
    public static func originalLightIcon(of app: URL) throws -> CGImage {
        guard let bundle = Bundle(url: app) else { throw AppIconSourceError.noIcon(app.path) }
        if let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = bundle.url(forResource: (file as NSString).deletingPathExtension, withExtension: "icns"),
           let image = try? IcnsFile(data: Data(contentsOf: url)).largestImage() {
            return try IcnsBuilder.scaled(image, to: sourcePixels)
        }
        if let name = bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String,
           let image = bundle.image(forResource: name) {
            return try render(image)
        }
        throw AppIconSourceError.noIcon(app.path)
    }

    /// The light image of a custom icon already on the bundle (one the user set, not AutoDark).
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
