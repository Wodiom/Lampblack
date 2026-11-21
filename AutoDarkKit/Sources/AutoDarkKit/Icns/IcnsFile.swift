import CoreGraphics
import Foundation
import ImageIO

public enum IcnsError: Error, Equatable {
    case notIcns
    case truncated
    case missingEntry(String)
    case undecodableImage(String)
    case encodeFailed
}

public struct IcnsEntry: Equatable, Sendable {
    public let type: String
    public let payload: Data
}

/// A parsed .icns file. The dark set, when present, is the nested
/// `0xFDD92FA8` entry that macOS switches to in Dark mode.
public final class IcnsFile: Sendable {
    /// Raw bytes of OSType 0xFDD92FA8.
    static let darkTypeBytes = Data([0xFD, 0xD9, 0x2F, 0xA8])
    /// The same OSType as a Latin-1 string, the form `IcnsEntry.type` uses.
    public static let darkType = typeName(darkTypeBytes)

    public let entries: [IcnsEntry]
    public let darkSet: IcnsFile?

    static func typeName(_ bytes: Data) -> String {
        String(data: bytes, encoding: .isoLatin1)!
    }

    public convenience init(data: Data) throws {
        guard data.count >= 8, data.prefix(4) == Data("icns".utf8) else { throw IcnsError.notIcns }
        let declared = Int(data.readUInt32(at: 4))
        guard declared <= data.count, declared >= 8 else { throw IcnsError.truncated }
        try self.init(entries: Self.parse(data.subdata(in: 8..<declared)))
    }

    init(entries all: [IcnsEntry]) throws {
        var dark: IcnsFile?
        var rest: [IcnsEntry] = []
        for entry in all {
            if entry.type == Self.darkType {
                dark = try IcnsFile(entries: Self.parse(entry.payload))
            } else {
                rest.append(entry)
            }
        }
        entries = rest
        darkSet = dark
    }

    /// Top-level entries of a whole icns file, the dark slot included as raw bytes.
    public static func rawEntries(in data: Data) throws -> [IcnsEntry] {
        guard data.count >= 8, data.prefix(4) == Data("icns".utf8) else { throw IcnsError.notIcns }
        return try parse(data.subdata(in: 8..<min(Int(data.readUInt32(at: 4)), data.count)))
    }

    static func parse(_ body: Data) throws -> [IcnsEntry] {
        var out: [IcnsEntry] = []
        var i = body.startIndex
        while i < body.endIndex {
            guard body.endIndex - i >= 8 else { throw IcnsError.truncated }
            let type = Self.typeName(body[i..<i + 4])
            let length = Int(body.readUInt32(at: i + 4 - body.startIndex))
            guard length >= 8, i + length <= body.endIndex else { throw IcnsError.truncated }
            out.append(IcnsEntry(type: type, payload: Data(body[i + 8..<i + length])))
            i += length
        }
        return out
    }

    public func image(for type: String) throws -> CGImage {
        guard let entry = entries.first(where: { $0.type == type }) else { throw IcnsError.missingEntry(type) }
        guard let source = CGImageSourceCreateWithData(entry.payload as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw IcnsError.undecodableImage(type) }
        return image
    }

    /// The largest decodable image, used as the source for generating a dark icon.
    public func largestImage() -> CGImage? {
        entries.compactMap { try? image(for: $0.type) }.max { $0.width < $1.width }
    }
}

extension Data {
    func readUInt32(at offset: Int) -> UInt32 {
        let base = startIndex + offset
        return self[base..<base + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }
}
