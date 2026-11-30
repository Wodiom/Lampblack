import CoreGraphics
import Foundation

/// Whether macOS gives an app's icon its own dark version in the Dark icon style. Since macOS 26 it
/// makes one for many icons that ship none (Slack, Visual Studio Code, most icons on a white
/// plate), so the bundle alone doesn't say whether the app still needs one. Icons with a dark
/// background of their own (Screen Studio, Tor Browser) macOS leaves as they are: they don't sit
/// on the system's dark plate, so they still need one.
///
/// Asks Icon Services, the framework the Dock and Finder draw icons with, for the app's icon in
/// Light and in Dark, whatever the icon style is set to right now. It reads the bundle's own icon
/// and ignores a custom icon on the app.
enum SystemDarkening {
    /// Dock and Finder sizes. macOS doesn't treat every size alike (Visual Studio Code keeps its
    /// light icon at 1024 px and gets a dark one at these), so a dark version at any of them counts.
    static let pixels = [128, 256, 512]
    /// Mean per-pixel difference (premultiplied RGBA, 0...1) between the Light and Dark icon above
    /// which macOS counts as having changed it. Icons it leaves alone come back identical (0);
    /// subtle changes, such as Logseq's teal plate turning black, measure about 0.027. Icons with
    /// their own dark background that macOS only retouches at the rim (Cursor, Tailscale) stay
    /// near 0.01 and still need a dark icon.
    static let changedBy: Float = 0.02
    /// Icon Services can hand out an empty image while it's still rendering a size.
    static let renderTimeout: TimeInterval = 2

    /// nil when Icon Services couldn't draw the icon, so nobody can tell what macOS shows.
    static func darkensIcon(of app: URL) -> Bool? {
        guard let icon = IconServices.bundleIcon(app) else { return nil }
        for pixels in pixels {
            guard let light = render(icon, pixels: pixels, dark: false),
                  let dark = render(icon, pixels: pixels, dark: true)
            else { return nil }
            if difference(light, dark) >= changedBy { return true }
        }
        return false
    }

    private static func difference(_ a: Bitmap, _ b: Bitmap) -> Float {
        var sum: Float = 0
        for i in stride(from: 0, to: a.data.count, by: 4) {
            let alphaA = a.data[i + 3], alphaB = b.data[i + 3]
            for c in 0..<3 { sum += abs(a.data[i + c] * alphaA - b.data[i + c] * alphaB) }
            sum += abs(alphaA - alphaB)
        }
        return sum / Float(a.data.count)
    }

    /// The icon at `pixels`, once it has something opaque in it.
    private static func render(_ icon: ISBundleIconType, pixels: Int, dark: Bool) -> Bitmap? {
        let descriptor = IconServices.descriptorClass.init(size: CGSize(width: pixels / 2, height: pixels / 2), scale: 2)
        descriptor.appearance = dark ? 1 : 0
        let deadline = Date().addingTimeInterval(renderTimeout)
        repeat {
            icon.prepareImages(forDescriptors: [descriptor])
            if let image = icon.image(forDescriptor: descriptor)?.cgImage,
               let bitmap = try? Bitmap(image, pixels: pixels), bitmap.alpha(pixels / 2, pixels / 2) > 0.5 {
                return bitmap
            }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        return nil
    }
}

// Icon Services is private. These protocols name the few methods used, so the calls go through the
// Objective-C runtime without linking the framework.

@objc protocol ISImageDescriptorType: NSObjectProtocol {
    init(size: CGSize, scale: CGFloat)
    /// 0 Light, 1 Dark.
    var appearance: Int { get set }
}

@objc protocol ISImageType: NSObjectProtocol {
    @objc(CGImage) var cgImage: CGImage? { get }
}

@objc protocol ISBundleIconType: NSObjectProtocol {
    init(bundleURL: URL)
    @objc(prepareImagesForImageDescriptors:) func prepareImages(forDescriptors: [ISImageDescriptorType])
    @objc(imageForDescriptor:) func image(forDescriptor: ISImageDescriptorType) -> ISImageType?
}

private enum IconServices {
    static let loaded = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY) != nil

    static let descriptorClass = unsafeBitCast(NSClassFromString("ISImageDescriptor")!, to: ISImageDescriptorType.Type.self)

    static func bundleIcon(_ app: URL) -> ISBundleIconType? {
        guard loaded, NSClassFromString("ISImageDescriptor") != nil,
              let iconClass = NSClassFromString("ISBundleIcon"),
              iconClass.instancesRespond(to: NSSelectorFromString("imageForDescriptor:")),
              iconClass.instancesRespond(to: NSSelectorFromString("prepareImagesForImageDescriptors:"))
        else { return nil }
        return unsafeBitCast(iconClass, to: ISBundleIconType.Type.self).init(bundleURL: app)
    }
}
