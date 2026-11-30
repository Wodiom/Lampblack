import CoreGraphics
import Foundation

/// Whether macOS already shows an app's icon dark in the Dark icon style. Since macOS 26 it makes a
/// dark version of many icons that ship none (Slack, Visual Studio Code, most icons on a white
/// plate), so the bundle alone doesn't say whether the app still shows a light icon in Dark.
/// Icons that are dark to begin with (Screen Studio, Tor Browser) it leaves as they are, and they
/// need nothing either.
///
/// Asks Icon Services, the framework the Dock and Finder draw icons with, for the app's icon in
/// Light and in Dark, whatever the icon style is set to right now. It reads the bundle's own icon
/// and ignores a custom icon on the app.
enum SystemDarkening {
    /// Dock and Finder sizes. macOS doesn't treat every size alike (Visual Studio Code keeps its
    /// light icon at 1024 px and gets a dark one at these), so a dark icon at any of them counts.
    static let pixels = [128, 256, 512]
    /// How much darker the middle of the Dark icon must be to count as darkened. Icons macOS
    /// leaves alone come back unchanged; the ones it darkens drop by 0.3 or more.
    static let darkenedBy: Float = 0.1
    /// Relative luminance under which the Dark icon's plate counts as dark: the system plate and
    /// dark purples sit near 0.01, Zoom's blue, the darkest plate Lampblack is for, near 0.14.
    static let darkPlate: Float = 0.05
    /// Icon Services can hand out an empty image while it's still rendering a size.
    static let renderTimeout: TimeInterval = 2

    /// nil when Icon Services couldn't draw the icon, so nobody can tell what macOS shows.
    static func showsDarkIcon(of app: URL) -> Bool? {
        guard let icon = IconServices.bundleIcon(app) else { return nil }
        for pixels in pixels {
            guard let light = look(icon, pixels: pixels, dark: false),
                  let dark = look(icon, pixels: pixels, dark: true)
            else { return nil }
            if light.middle - dark.middle >= darkenedBy { return true }
            if let plate = dark.plate, plate < darkPlate { return true }
        }
        return false
    }

    private struct Look {
        /// Mean luminance of the opaque pixels in the middle of the icon.
        let middle: Float
        /// Median luminance along a ring just inside the plate's edge, where logos rarely reach;
        /// nil for a free-standing shape that leaves most of the ring empty.
        let plate: Float?

        init?(_ bitmap: Bitmap) {
            var sum: Float = 0, count: Float = 0
            let step = max(1, bitmap.width / 64)
            for y in stride(from: bitmap.height / 8, to: bitmap.height * 7 / 8, by: step) {
                for x in stride(from: bitmap.width / 8, to: bitmap.width * 7 / 8, by: step) where bitmap.alpha(x, y) > 0.5 {
                    sum += ContrastFixer.luminance(bitmap.rgb(x, y))
                    count += 1
                }
            }
            guard count > 0 else { return nil }
            middle = sum / count

            let size = bitmap.width
            let near = size * 14 / 100, far = size - 1 - near
            var ring: [(Int, Int)] = []
            for t in stride(from: size / 5, to: size * 4 / 5, by: step) {
                ring += [(t, near), (t, far), (near, t), (far, t)]
            }
            let values = ring.filter { bitmap.alpha($0.0, $0.1) > 0.5 }.map { ContrastFixer.luminance(bitmap.rgb($0.0, $0.1)) }.sorted()
            plate = values.count * 2 >= ring.count ? values[values.count / 2] : nil
        }
    }

    private static func look(_ icon: ISBundleIconType, pixels: Int, dark: Bool) -> Look? {
        let descriptor = IconServices.descriptorClass.init(size: CGSize(width: pixels / 2, height: pixels / 2), scale: 2)
        descriptor.appearance = dark ? 1 : 0
        let deadline = Date().addingTimeInterval(renderTimeout)
        repeat {
            icon.prepareImages(forDescriptors: [descriptor])
            if let image = icon.image(forDescriptor: descriptor)?.cgImage,
               let bitmap = try? Bitmap(image), let look = Look(bitmap) {
                return look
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
