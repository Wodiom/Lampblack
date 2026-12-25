import CoreML
import Foundation

/// A small neural network that tells an icon's logo from its background.
///
/// It was trained on layered Icon Composer files, where which pixels are background is known
/// exactly, so it knows what colours alone can't say: that the white hand on a red stop sign is
/// part of the logo while the hole in a letter isn't, and that a glow or a second tone behind the
/// logo is background.
enum LogoModel {
    /// The network reads the icon's plate, cropped to its box, at this many pixels a side.
    static let size = 256

    // Loading takes a moment, so one model serves every icon; `lock` keeps calls to it apart.
    nonisolated(unsafe) private static let model: Result<MLModel, Error> = Result {
        guard let url = Bundle.module.url(forResource: "LogoModel", withExtension: "mlmodelc") else {
            throw GenerateError.modelMissing
        }
        let configuration = MLModelConfiguration()
        // Same result on every Mac, with no wait for the Neural Engine to compile it.
        configuration.computeUnits = .cpuOnly
        return try MLModel(contentsOf: url, configuration: configuration)
    }
    private static let lock = NSLock()

    /// How much of each pixel is logo, 0...1, row by row. `icon` is the plate filling a
    /// `size` x `size` bitmap.
    static func logoShare(of icon: Bitmap) throws -> [Float] {
        let model = try model.get(), count = size * size
        let input = try MLMultiArray(shape: [1, 4, size as NSNumber, size as NSNumber], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, strides in
            for y in 0..<size {
                for x in 0..<size {
                    let i = icon.index(x, y), alpha = icon.data[i + 3], at = y * strides[2] + x * strides[3]
                    for c in 0..<3 { buffer[c * strides[1] + at] = icon.data[i + c] * alpha }
                    buffer[3 * strides[1] + at] = alpha
                }
            }
        }
        let output = try lock.withLock {
            try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["icon": input])).featureValue(for: "logo")?.multiArrayValue
        }
        guard let output, output.count == count else { throw GenerateError.modelMissing }
        var share = [Float](repeating: 0, count: count)
        output.withUnsafeBufferPointer(ofType: Float.self) { buffer in
            let strides = output.strides.map(\.intValue)
            for y in 0..<size {
                for x in 0..<size { share[y * size + x] = buffer[y * strides[2] + x * strides[3]] }
            }
        }
        return share
    }
}
