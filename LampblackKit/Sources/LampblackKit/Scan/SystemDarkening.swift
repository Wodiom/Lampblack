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
    /// How much darker the middle of the Dark icon must be to count as darkened. Icons macOS
    /// leaves alone come back unchanged; the ones it darkens drop by 0.3 or more.
    static let darkenedBy: Float = 0.1
    /// Icon Services can hand out an empty image while it's still rendering a size.
    static let renderTimeout: TimeInterval = 2

    /// nil when Icon Services couldn't draw the icon, so nobody can tell what macOS shows.
    static func darkensIcon(of app: URL) -> Bool? {
        guard let icon = IconServices.bundleIcon(app) else { return nil }
        for pixels in pixels {
            guard let light = brightness(icon, pixels: pixels, dark: false),
                  let dark = brightness(icon, pixels: pixels, dark: true)
            else { return nil }
            if light - dark >= darkenedBy { return true }
        }
        return false
    }

    /// Mean luminance of the opaque pixels in the middle of the icon.
    private static func middleBrightness(_ bitmap: Bitmap) -> Float? {
        var sum: Float = 0, count: Float = 0
        let step = max(1, bitmap.width / 64)
        for y in stride(from: bitmap.height / 8, to: bitmap.height * 7 / 8, by: step) {
            for x in stride(from: bitmap.width / 8, to: bitmap.width * 7 / 8, by: step) where bitmap.alpha(x, y) > 0.5 {
                sum += ContrastFixer.luminance(bitmap.rgb(x, y))
                count += 1
            }
        }
        return count > 0 ? sum / count : nil
    }

    private static func brightness(_ icon: ISBundleIconType, pixels: Int, dark: Bool) -> Float? {
        let descriptor = IconServices.descriptorClass.init(size: CGSize(width: pixels / 2, height: pixels / 2), scale: 2)
        descriptor.appearance = dark ? 1 : 0
        let deadline = Date().addingTimeInterval(renderTimeout)
        repeat {
            icon.prepareImages(forDescriptors: [descriptor])
            if let image = icon.image(forDescriptor: descriptor)?.cgImage,
               let bitmap = try? Bitmap(image), let value = middleBrightness(bitmap) {
                return value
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
