import AppKit
import Darwin
import Foundation

public enum CustomIconError: Error, Equatable {
    case xattr(String, Int32)
    case badResourceFork
}

/// A custom icon that was on the bundle before Lampblack replaced it, kept so Revert can put it back.
public struct PreviousIcon: Codable, Equatable, Sendable {
    public let resourceFork: Data
}

/// Sets a Finder custom icon on a bundle the same way Finder's Get Info does: an invisible
/// `Icon\r` file whose resource fork holds the icns, plus the custom-icon flag on the bundle.
///
/// `NSWorkspace.setIcon(_:forFile:)` can't be used: it re-encodes the image and drops the
/// embedded dark set. Nothing inside the bundle's `Contents` is ever written.
public enum CustomIconWriter {
    static let iconFileName = "Icon\r"
    static let resourceForkAttr = "com.apple.ResourceFork"
    static let finderInfoAttr = "com.apple.FinderInfo"
    static let hasCustomIconFlag: UInt16 = 0x0400
    static let isInvisibleFlag: UInt16 = 0x4000
    /// Resource ID Finder uses for custom icons (kCustomIconResource).
    static let customIconResourceID: Int16 = -16455

    public static func hasCustomIcon(_ bundle: URL) -> Bool {
        finderFlags(bundle.path) & hasCustomIconFlag != 0
            && FileManager.default.fileExists(atPath: iconFile(bundle).path)
    }

    /// The bundle's custom icon, if it has one.
    public static func customIcon(_ bundle: URL) -> PreviousIcon? {
        guard hasCustomIcon(bundle) else { return nil }
        return try? PreviousIcon(resourceFork: getXattr(iconFile(bundle).path, resourceForkAttr))
    }

    /// Writes `icns` as the bundle's custom icon. Returns the custom icon it replaced, if any.
    @discardableResult
    public static func apply(icns: Data, to bundle: URL) throws -> PreviousIcon? {
        let previous = customIcon(bundle)
        try write(resourceFork: resourceFork(icns: icns), to: bundle)
        try setXattr(iconFile(bundle).path, lampblackMarkerAttr, Data([1]))
        return previous
    }

    /// Removes Lampblack's custom icon, or puts back the one it replaced.
    public static func revert(_ bundle: URL, restoring previous: PreviousIcon?) throws {
        if let previous {
            try write(resourceFork: previous.resourceFork, to: bundle)
            return
        }
        try? FileManager.default.removeItem(at: iconFile(bundle))
        try setFinderFlags(bundle.path, finderFlags(bundle.path) & ~hasCustomIconFlag)
        refresh(bundle)
    }

    /// The icns stored in a custom-icon resource fork.
    public static func icns(fromResourceFork fork: Data) throws -> Data {
        guard fork.count >= 16 else { throw CustomIconError.badResourceFork }
        let dataOffset = Int(fork.readUInt32(at: 0))
        guard dataOffset + 4 <= fork.count else { throw CustomIconError.badResourceFork }
        let length = Int(fork.readUInt32(at: dataOffset))
        guard dataOffset + 4 + length <= fork.count else { throw CustomIconError.badResourceFork }
        return fork.subdata(in: dataOffset + 4..<dataOffset + 4 + length)
    }

    static func iconFile(_ bundle: URL) -> URL { bundle.appendingPathComponent(iconFileName) }

    /// Set on the `Icon\r` file of icons Lampblack wrote, so a scan can tell them from the user's own.
    static let lampblackMarkerAttr = "com.magicelklabs.lampblack"

    public static func isLampblackIcon(_ bundle: URL) -> Bool {
        hasCustomIcon(bundle) && (try? getXattr(iconFile(bundle).path, lampblackMarkerAttr)) != nil
    }

    private static func write(resourceFork: Data, to bundle: URL) throws {
        let icon = iconFile(bundle)
        if !FileManager.default.fileExists(atPath: icon.path) {
            guard FileManager.default.createFile(atPath: icon.path, contents: Data()) else {
                throw CustomIconError.xattr(icon.path, errno)
            }
            // The helper runs as root; the file should belong to whoever owns the app, as Finder's would.
            var owner = stat()
            if stat(bundle.path, &owner) == 0 { chown(icon.path, owner.st_uid, owner.st_gid) }
        }
        // A resource fork is written like file contents: a shorter one would leave the old one's tail behind.
        removexattr(icon.path, resourceForkAttr, XATTR_NOFOLLOW)
        try setXattr(icon.path, resourceForkAttr, resourceFork)
        removexattr(icon.path, lampblackMarkerAttr, XATTR_NOFOLLOW)
        try setFinderFlags(icon.path, isInvisibleFlag)
        try setFinderFlags(bundle.path, finderFlags(bundle.path) | hasCustomIconFlag)
        refresh(bundle)
    }

    /// A resource fork holding one `'icns'` resource with the custom-icon ID.
    static func resourceFork(icns: Data) -> Data {
        let dataOffset: UInt32 = 256
        var resourceData = Data()
        resourceData.appendUInt32(UInt32(icns.count))
        resourceData.append(icns)

        var map = Data(count: 16 + 4 + 2) // header copy, next-map handle, file ref
        map.append(contentsOf: [0, 0]) // attributes
        map.append(contentsOf: [0, 28]) // type list offset, from map start
        map.append(contentsOf: [0, 50]) // name list offset: empty list right after the references
        map.append(contentsOf: [0, 0]) // type count - 1
        map.append(Data("icns".utf8))
        map.append(contentsOf: [0, 0]) // resources of this type - 1
        map.append(contentsOf: [0, 10]) // reference list offset, from type list start
        let id = UInt16(bitPattern: customIconResourceID)
        map.append(contentsOf: [UInt8(id >> 8), UInt8(id & 0xFF)])
        map.append(contentsOf: [0xFF, 0xFF]) // no name
        map.append(contentsOf: [0, 0, 0, 0]) // attributes + offset 0 into resource data
        map.append(contentsOf: [0, 0, 0, 0]) // handle

        let mapOffset = dataOffset + UInt32(resourceData.count)
        var header = Data()
        header.appendUInt32(dataOffset)
        header.appendUInt32(mapOffset)
        header.appendUInt32(UInt32(resourceData.count))
        header.appendUInt32(UInt32(map.count))
        map.replaceSubrange(0..<16, with: header)

        var fork = header
        fork.append(Data(count: Int(dataOffset) - header.count))
        fork.append(resourceData)
        fork.append(map)
        return fork
    }

    /// Bumps the bundle's modification date so Finder and the Dock drop their cached icon.
    private static func refresh(_ bundle: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: bundle.path)
        NSWorkspace.shared.noteFileSystemChanged(bundle.path)
    }

    // MARK: Finder info and xattrs

    private static func finderFlags(_ path: String) -> UInt16 {
        guard let info = try? getXattr(path, finderInfoAttr), info.count >= 10 else { return 0 }
        return UInt16(info[8]) << 8 | UInt16(info[9])
    }

    private static func setFinderFlags(_ path: String, _ flags: UInt16) throws {
        var info = (try? getXattr(path, finderInfoAttr)) ?? Data(count: 32)
        if info.count < 32 { info.append(Data(count: 32 - info.count)) }
        info[8] = UInt8(flags >> 8)
        info[9] = UInt8(flags & 0xFF)
        if info == Data(count: 32) {
            removexattr(path, finderInfoAttr, XATTR_NOFOLLOW)
        } else {
            try setXattr(path, finderInfoAttr, info)
        }
    }

    static func getXattr(_ path: String, _ name: String) throws -> Data {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { throw CustomIconError.xattr(name, errno) }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read >= 0 else { throw CustomIconError.xattr(name, errno) }
        return data.prefix(read)
    }

    private static func setXattr(_ path: String, _ name: String, _ value: Data) throws {
        let result = value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        guard result == 0 else { throw CustomIconError.xattr(name, errno) }
    }
}
