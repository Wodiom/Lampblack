import CoreGraphics
import Foundation
import simd

/// Whether macOS gives an app's icon a usable dark version of its own in the Dark icon style.
/// Since macOS 26 it makes one for many icons that ship none (Slack, Visual Studio Code, most icons
/// on a white plate), so the bundle alone doesn't say whether the app still needs one. Icons with a
/// dark background of their own (Screen Studio, Tor Browser) macOS leaves as they are: they don't
/// sit on the system's dark plate, so they still need one. A blackish logo macOS darkens along
/// with its background (Ollama's llama, Minecraft's creeper) all but vanishes into the dark plate,
/// so that version doesn't count either.
///
/// Asks Icon Services, the framework the Dock and Finder draw icons with, for the app's icon in
/// Light and in Dark, whatever the icon style is set to right now. It reads the bundle's own icon
/// and ignores a custom icon on the app.
public enum SystemDarkening {
    /// The sizes the Dock draws icons at. macOS doesn't treat every size alike: Visual Studio Code
    /// is dark at these and light at 1024 px, while GoPlayer and Zoho Sheet are dark at 512 px only
    /// and stay bright in the Dock. So the icon has to be dark at every one of these.
    static let pixels = [128, 256]
    /// Mean per-pixel difference (premultiplied RGBA, 0...1) between the Light and Dark icon above
    /// which macOS counts as having changed it. Icons it leaves alone come back identical (0);
    /// subtle changes, such as Logseq's teal plate turning black, measure about 0.027. Icons with
    /// their own dark background that macOS only retouches at the rim (Cursor, Tailscale) stay
    /// near 0.01 and still need a dark icon.
    static let changedBy: Float = 0.02
    /// Share of the logo that must still stand out from the plate in macOS's dark version. Ollama's
    /// black llama scores 0.02 and Minecraft's creeper 0.07, and both vanish. Logos with a dark
    /// outline around light parts lose only the outline and stay readable: Notion Calendar 0.27,
    /// Notion 0.30, Transmission 0.38, Hytale's shield 0.47. Most others score 0.7 and up.
    static let minVisibleLogo: Float = 0.2
    /// Logo pixels are the ones this far (RGB distance) from the light icon's plate colour, and a
    /// logo pixel stands out in Dark when it is this far from the dark plate's colour...
    static let logoDistance: Float = 0.3
    /// ...or has at least this contrast ratio against it.
    static let visibleContrast: Float = 1.6
    /// Icon Services can hand out an empty image while it's still rendering a size.
    static let renderTimeout: TimeInterval = 2

    /// nil when Icon Services couldn't draw the icon, so nobody can tell what macOS shows.
    static func darkensIcon(of app: URL) -> Bool? {
        guard let icon = IconServices.bundleIcon(app) else { return nil }
        for pixels in pixels {
            guard let light = render(icon, pixels: pixels, dark: false),
                  let dark = render(icon, pixels: pixels, dark: true)
            else { return nil }
            guard difference(light, dark) >= changedBy, visibleLogoShare(light: light, dark: dark) >= minVisibleLogo else { return false }
        }
        return true
    }

    /// The icon as macOS draws it in Dark at `pixels`, for showing next to Lampblack's.
    public static func darkIcon(of app: URL, pixels: Int = 256) -> CGImage? {
        guard let icon = IconServices.bundleIcon(app) else { return nil }
        return try? render(icon, pixels: pixels, dark: true)?.cgImage()
    }

    /// The icon as macOS draws it in Light at `pixels`, whatever the icon style is set to.
    static func lightIcon(of app: URL, pixels: Int) -> CGImage? {
        guard let icon = IconServices.bundleIcon(app) else { return nil }
        return try? render(icon, pixels: pixels, dark: false)?.cgImage()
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

    /// How much of the logo still stands out from the plate in the dark version.
    static func visibleLogoShare(light: Bitmap, dark: Bitmap) -> Float {
        guard let lightPlate = plateColour(light), let darkPlate = plateColour(dark) else { return 1 }
        let darkPlateLuminance = ContrastFixer.luminance(darkPlate)
        let size = light.width, step = max(1, size / 128)
        var logo: Float = 0, visible: Float = 0
        for y in stride(from: size / 5, to: size * 4 / 5, by: step) {
            for x in stride(from: size / 5, to: size * 4 / 5, by: step) where light.alpha(x, y) > 0.5 {
                guard simd_distance(light.rgb(x, y), lightPlate) >= logoDistance else { continue }
                logo += 1
                let c = dark.rgb(x, y)
                if simd_distance(c, darkPlate) >= logoDistance
                    || ContrastFixer.contrast(ContrastFixer.luminance(c), darkPlateLuminance) >= visibleContrast {
                    visible += 1
                }
            }
        }
        return logo > 0 ? visible / logo : 1
    }

    /// Median colour along a ring just inside the plate's edge, where logos rarely reach.
    private static func plateColour(_ bitmap: Bitmap) -> SIMD3<Float>? {
        let size = bitmap.width, near = size * 14 / 100, far = size - 1 - near
        var r: [Float] = [], g: [Float] = [], b: [Float] = []
        for t in stride(from: size / 5, to: size * 4 / 5, by: max(1, size / 128)) {
            for (x, y) in [(t, near), (t, far), (near, t), (far, t)] where bitmap.alpha(x, y) > 0.5 {
                let c = bitmap.rgb(x, y)
                r.append(c.x); g.append(c.y); b.append(c.z)
            }
        }
        guard !r.isEmpty else { return nil }
        func median(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        return SIMD3(median(r), median(g), median(b))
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
