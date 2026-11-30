import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum IcnsBuilder {
    /// PNG entry types and their pixel sizes, 16 pt to 512 pt @2x.
    public static let sizeTypes: [(type: String, pixels: Int)] = [
        ("ic11", 32), ("ic12", 64), ("ic07", 128), ("ic13", 256),
        ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024),
    ]

    /// An icns holding `light` at every size, plus `dark` in the dark slot.
    /// Each image is drawn at its own size from the given source.
    public static func build(light: CGImage, dark: CGImage) throws -> Data {
        try build(light: { _ in light }, dark: { _ in dark })
    }

    /// An icns with no dark slot, as most apps ship.
    public static func build(light: CGImage) throws -> Data {
        try file(body: entries { _ in light })
    }

    /// Per-size sources, for callers that render each size separately.
    public static func build(light: (Int) throws -> CGImage, dark: (Int) throws -> CGImage) throws -> Data {
        var body = try entries { try light($0) }
        let darkBody = try entries { try dark($0) }
        body.append(IcnsFile.darkTypeBytes)
        body.appendUInt32(UInt32(darkBody.count + 8))
        body.append(darkBody)
        return file(body: body)
    }

    /// An icns holding `entries` as they are, such as the dark set lifted out of a full icon.
    public static func icns(entries: [IcnsEntry]) -> Data {
        var body = Data()
        for entry in entries {
            body.append(Data(entry.type.utf8))
            body.appendUInt32(UInt32(entry.payload.count + 8))
            body.append(entry.payload)
        }
        return file(body: body)
    }

    private static func file(body: Data) -> Data {
        var file = Data("icns".utf8)
        file.appendUInt32(UInt32(body.count + 8))
        file.append(body)
        return file
    }

    private static func entries(_ image: (Int) throws -> CGImage) throws -> Data {
        var out = Data()
        for (type, pixels) in sizeTypes {
            let png = try pngData(scaled(try image(pixels), to: pixels))
            out.append(Data(type.utf8))
            out.appendUInt32(UInt32(png.count + 8))
            out.append(png)
        }
        return out
    }

    public static func scaled(_ image: CGImage, to pixels: Int) throws -> CGImage {
        if image.width == pixels, image.height == pixels { return image }
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw IcnsError.encodeFailed }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let out = ctx.makeImage() else { throw IcnsError.encodeFailed }
        return out
    }

    public static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw IcnsError.encodeFailed }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw IcnsError.encodeFailed }
        return data as Data
    }
}
