import CoreGraphics
import Foundation

/// An icon the user brought for an app: a dark image, a light one, or both. Each is used as it is,
/// or set on macOS's plate for its appearance the way Lampblack sets logos. Without a dark image,
/// Lampblack makes the dark icon from the light one.
public struct OwnIcon: @unchecked Sendable {
    public struct Choice {
        public var image: CGImage
        public var onPlate: Bool

        public init(image: CGImage, onPlate: Bool) {
            self.image = image
            self.onPlate = onPlate
        }
    }

    public var dark: Choice?
    public var light: Choice?
    let darkPlate: Plate
    let lightPlate: Plate

    public init(dark: Choice?, light: Choice?, darkPlate: Plate, lightPlate: Plate) {
        self.dark = dark
        self.light = light
        self.darkPlate = darkPlate
        self.lightPlate = lightPlate
    }

    public var own: AppRecord.Own { light == nil ? .dark : .darkAndLight }

    /// The dark icon by pixel size, or nil when there's nothing to make it from.
    public func darkIcon() throws -> ((Int) throws -> CGImage)? {
        if let dark { return try sized(dark, plate: darkPlate) }
        guard let light else { return nil }
        let made = try DarkGenerator(plate: darkPlate).generate(light: sized(light, plate: lightPlate)(AppIconSource.sourcePixels))
        return { pixels in
            guard let image = made.image(pixels: pixels) else { throw PlateCaptureError.renderFailed(pixels) }
            return image
        }
    }

    /// The light icon by pixel size, when the user brought one.
    public func lightIcon() throws -> ((Int) throws -> CGImage)? {
        try light.map { try sized($0, plate: lightPlate) }
    }

    /// The icns the helper keeps: the light icon with the dark one in the dark slot. Without a
    /// light icon from the user the light half is never shown, so it's the app's own icon when
    /// that could be read, else the dark icon.
    public func icns(appLight: CGImage?) throws -> Data {
        guard let dark = try darkIcon() else { throw IconServiceError.badIcon }
        let light = try lightIcon() ?? appLight.map { image in { _ in image } } ?? dark
        return try IcnsBuilder.build(light: light, dark: dark)
    }

    /// The image as it is at every size, or set on `plate`. A bare logo is kept whole; a full icon
    /// has its logo lifted onto the plate.
    private func sized(_ choice: Choice, plate: Plate) throws -> (Int) throws -> CGImage {
        guard choice.onPlate else { return { _ in choice.image } }
        let icon = try DarkGenerator(plate: plate).generate(light: choice.image)
        return { pixels in
            guard let image = icon.image(pixels: pixels) else { throw PlateCaptureError.renderFailed(pixels) }
            return image
        }
    }
}
