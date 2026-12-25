public enum GenerateError: Error, Equatable {
    case bitmapContext
    case imageEncode
    case composite
    case emptyPlate
    case modelMissing
}

import CoreGraphics
import Foundation

/// Straight-alpha sRGB pixels, rows top to bottom, components 0...1.
struct Bitmap {
    let width: Int
    let height: Int
    var data: [Float]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        data = Array(repeating: 0, count: width * height * 4)
    }

    init(_ image: CGImage, pixels: Int? = nil) throws {
        let w = pixels ?? image.width, h = pixels ?? image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw GenerateError.bitmapContext }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w
        height = h
        data = [Float](repeating: 0, count: w * h * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let a = Float(bytes[i + 3]) / 255
            data[i + 3] = a
            guard a > 0 else { continue }
            for c in 0..<3 { data[i + c] = min(1, Float(bytes[i + c]) / 255 / a) }
        }
    }

    @inline(__always) func index(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }
    @inline(__always) func alpha(_ x: Int, _ y: Int) -> Float { data[index(x, y) + 3] }
    @inline(__always) func rgb(_ x: Int, _ y: Int) -> SIMD3<Float> {
        let i = index(x, y)
        return SIMD3(data[i], data[i + 1], data[i + 2])
    }

    mutating func set(_ x: Int, _ y: Int, _ rgb: SIMD3<Float>, _ a: Float) {
        let i = index(x, y)
        data[i] = rgb.x; data[i + 1] = rgb.y; data[i + 2] = rgb.z; data[i + 3] = a
    }

    /// Bounding box of pixels with alpha above `threshold`, in top-left pixel coordinates.
    func opaqueBounds(threshold: Float = 0.5) -> CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where alpha(x, y) > threshold {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    func cgImage() throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: data.count, by: 4) {
            let a = max(0, min(1, data[i + 3]))
            bytes[i + 3] = UInt8((a * 255).rounded())
            for c in 0..<3 { bytes[i + c] = UInt8((max(0, min(1, data[i + c])) * a * 255).rounded()) }
        }
        let cfData = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: cfData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw GenerateError.imageEncode }
        return image
    }
}
