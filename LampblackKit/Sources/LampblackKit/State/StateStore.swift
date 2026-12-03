import CryptoKit
import Foundation

/// An app that carries, or should carry, a Lampblack icon.
public struct AppRecord: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case applied
        /// The app updated to a new light icon; the old dark icon no longer matches it.
        case needsNewIcon
    }

    /// An icon the user brought instead of the one Lampblack makes.
    public enum Own: String, Codable, Sendable {
        /// Their dark icon; Lampblack's icon comes off while icons are light, as usual.
        case dark
        /// Their dark icon, and the icns's light half is their light icon, shown while icons are light.
        case darkAndLight
    }

    public var path: String
    public var bundleID: String?
    /// `AppIconSource.fingerprint` of the light icon the dark icon was made from.
    public var lightFingerprint: String
    /// Name of the applied icns in the store's `icons` folder.
    public var icon: String
    /// Name of the resource fork in `previous` holding the custom icon Lampblack replaced, if any.
    public var previousIcon: String?
    public var state: State
    /// Set when the user brought the icon: it stays through updates that change the app's own
    /// icon, since it wasn't made from that icon.
    public var own: Own?
}

/// Everything the helper remembers: `state.json` plus the icon files it names. Icons are kept as
/// files beside the JSON, named by their hash, so the JSON stays small.
final class StateStore {
    private let folder: URL
    private(set) var records: [AppRecord]
    /// Whether the Mac was in Dark mode when the app last said; Light until it does.
    private(set) var dark: Bool

    private var stateFile: URL { folder.appendingPathComponent("state.json") }
    private var appearanceFile: URL { folder.appendingPathComponent("appearance") }
    private var icons: URL { folder.appendingPathComponent("icons") }
    private var previous: URL { folder.appendingPathComponent("previous") }

    init(folder: URL) throws {
        let fm = FileManager.default
        for dir in [folder, folder.appendingPathComponent("icons"), folder.appendingPathComponent("previous")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        }
        let file = folder.appendingPathComponent("state.json")
        self.folder = folder
        records = fm.fileExists(atPath: file.path) ? try JSONDecoder().decode([AppRecord].self, from: Data(contentsOf: file)) : []
        dark = (try? String(contentsOf: folder.appendingPathComponent("appearance"), encoding: .utf8)) == "dark"
    }

    func setDark(_ dark: Bool) throws {
        try Data((dark ? "dark" : "light").utf8).write(to: appearanceFile, options: .atomic)
        self.dark = dark
    }

    func record(for path: String) -> AppRecord? { records.first { $0.path == path } }

    func save(_ record: AppRecord) throws {
        records.removeAll { $0.path == record.path }
        records.append(record)
        try commit()
    }

    func remove(_ path: String) throws {
        records.removeAll { $0.path == path }
        try commit()
    }

    func storeIcon(_ data: Data) throws -> String { try store(data, in: icons, ext: "icns") }
    func storePrevious(_ fork: Data) throws -> String { try store(fork, in: previous, ext: "rsrc") }
    func icon(_ name: String) throws -> Data { try Data(contentsOf: icons.appendingPathComponent(name)) }
    func previous(_ name: String) throws -> Data { try Data(contentsOf: previous.appendingPathComponent(name)) }

    private func store(_ data: Data, in dir: URL, ext: String) throws -> String {
        let name = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "." + ext
        let url = dir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        return name
    }

    /// Writes the JSON, then deletes icon files no record names any more.
    private func commit() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: stateFile, options: .atomic)
        let used = Set(records.flatMap { [$0.icon, $0.previousIcon].compactMap { $0 } })
        for dir in [icons, previous] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !used.contains(file) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
            }
        }
    }
}
