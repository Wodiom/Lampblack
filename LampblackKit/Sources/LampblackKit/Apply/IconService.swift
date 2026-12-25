import Foundation

public enum IconServiceError: Error, Equatable, CustomStringConvertible {
    /// Not an app bundle in one of the folders Lampblack looks after.
    case notAllowed(String)
    case badIcon
    case notApplied(String)
    case failed(String)
    /// macOS App Management refused the write: Lampblack doesn't have Full Disk Access, which is
    /// the only permission the helper can use for notarized apps.
    case needsFullDiskAccess(String)

    public var description: String {
        switch self {
        case .notAllowed(let path): "\(path) isn't an app in the Applications folders."
        case .badIcon: "The icon data isn't an icns file."
        case .notApplied(let path): "\(path) doesn't have a Lampblack icon."
        case .failed(let why): why
        case .needsFullDiskAccess(let path):
            "Lampblack needs Full Disk Access to change the icon of \(FileManager.default.displayName(atPath: path))."
        }
    }
}

/// Applies and reverts Lampblack icons and remembers them, so they can be put back after an app
/// update and reverted later, even across restarts. The privileged helper runs one of these.
/// Calls are serialized, so the helper's XPC connections and its folder watcher can share it.
///
/// In Dark mode each app carries its dark icon on its own; in Light mode Lampblack's icon comes off
/// and the app shows its own icon again. One icon carrying both would be simpler, but the Dock only
/// ever draws the first image of a custom icon, so it would stay light there.
public final class IconService: @unchecked Sendable {
    private let store: StateStore
    private let allowedFolders: [String]
    private let lock = NSLock()

    /// `stateFolder` holds the records; only apps in `allowedFolders` (or one folder below) are touched.
    public init(stateFolder: URL, allowedFolders: [URL]) throws {
        store = try StateStore(folder: stateFolder)
        self.allowedFolders = allowedFolders.map { $0.resolvingSymlinksInPath().path }
    }

    /// Where the helper keeps its state. Everyone can read it; only the helper writes there.
    public static let stateFolder = URL(fileURLWithPath: "/Library/Application Support/Lampblack")

    /// The applied icons, named by `AppRecord.icon`.
    static func iconsFolder(in stateFolder: URL) -> URL { stateFolder.appendingPathComponent("icons") }

    /// `/Applications` and every user's `~/Applications`.
    public static var systemFolders: [URL] {
        let users = (try? FileManager.default.contentsOfDirectory(atPath: "/Users")) ?? []
        return [URL(fileURLWithPath: "/Applications")]
            + users.filter { !$0.hasPrefix(".") }.map { URL(fileURLWithPath: "/Users/\($0)/Applications") }
    }

    public var records: [AppRecord] { lock.withLock { store.records } }

    /// `icns` holds the light icon with the dark one in its dark slot. Only the set for the current
    /// appearance is written: the dark one in Dark mode, and in Light mode the light one when it is
    /// the user's own (`own == .darkAndLight`), otherwise nothing.
    public func apply(app: URL, icns: Data, own: AppRecord.Own? = nil) throws {
        try lock.withLock {
            let path = try checked(app)
            guard (try? IcnsFile(data: icns))?.darkSet != nil else { throw IconServiceError.badIcon }
            let fingerprint = try AppIconSource.fingerprint(of: app)
            let existing = store.record(for: path)
            // Re-applying over Lampblack's own icon must keep the user's icon from before the first apply.
            var previous = existing?.previousIcon
            if let shown = try shownIcon(icns, own: own) {
                let wasOurs = CustomIconWriter.isLampblackIcon(app)
                let replaced = try writing(path) { try CustomIconWriter.apply(icns: shown, to: app) }
                if !wasOurs, let replaced { previous = try store.storePrevious(replaced.resourceFork) }
            } else if CustomIconWriter.isLampblackIcon(app) {
                // The user's light icon is on, and the new icon has none.
                try writing(path) { try CustomIconWriter.revert(app, restoring: previousIcon(previous)) }
            } else if existing == nil, let users = CustomIconWriter.customIcon(app) {
                // Nothing to write in Light mode, but the user's icon has to be kept for when Dark covers it.
                previous = try store.storePrevious(users.resourceFork)
            }
            try store.save(AppRecord(path: path, bundleID: Bundle(url: app)?.bundleIdentifier, lightFingerprint: fingerprint,
                                     icon: store.storeIcon(icns), previousIcon: previous, state: .applied, own: own))
        }
    }

    /// Switches every app to the icon for the new appearance. Returns the apps whose icon changed.
    @discardableResult
    public func setAppearance(dark: Bool) throws -> [String] {
        try lock.withLock {
            guard dark != store.dark else { return [] }
            try store.setDark(dark)
            var changed: [String] = []
            for var record in store.records where record.state == .applied {
                let app = URL(fileURLWithPath: record.path)
                guard FileManager.default.fileExists(atPath: record.path) else { continue }
                do {
                    // Updated while in Light mode to a new light icon: the old dark icon no longer matches.
                    if dark, record.own == nil, try AppIconSource.fingerprint(of: app) != record.lightFingerprint {
                        record.state = .needsNewIcon
                        try store.save(record)
                        continue
                    }
                    if let shown = try shownIcon(record) {
                        try writing(record.path) { try CustomIconWriter.apply(icns: shown, to: app) }
                    } else {
                        guard CustomIconWriter.isLampblackIcon(app) else { continue }
                        try writing(record.path) { try CustomIconWriter.revert(app, restoring: previousIcon(record.previousIcon)) }
                    }
                    changed.append(record.path)
                } catch {
                    continue
                }
            }
            return changed
        }
    }

    public func revert(app: URL) throws {
        try lock.withLock {
            let path = app.standardizedFileURL.path
            guard let record = store.record(for: path) else { throw IconServiceError.notApplied(path) }
            try revert(record)
        }
    }

    /// Reverts every app; returns the ones that failed, with why.
    public func revertAll() -> [String: String] {
        lock.withLock {
            var failures: [String: String] = [:]
            for record in store.records {
                do { try revert(record) } catch { failures[record.path] = "\(error)" }
            }
            return failures
        }
    }

    /// Runs `body` once no change is under way, holding off new ones until it returns.
    public func whenIdle<T>(_ body: () throws -> T) rethrows -> T {
        try lock.withLock(body)
    }

    /// Puts Lampblack icons back on apps that lost them, which is what an app update does. When the
    /// update brought a new light icon, the old dark icon is left off and the record waits for a new
    /// one, unless the user brought it. Returns the paths it re-applied. In Light mode apps show
    /// their own icons, so only the user's own light icons are put back.
    @discardableResult
    public func reconcile() -> [String] {
        lock.withLock {
            var restored: [String] = []
            for var record in store.records where record.state == .applied {
                let app = URL(fileURLWithPath: record.path)
                guard FileManager.default.fileExists(atPath: record.path), !CustomIconWriter.isLampblackIcon(app),
                      let shown = try? shownIcon(record) else { continue }
                // The user set an icon of their own after Lampblack's: theirs wins.
                if CustomIconWriter.hasCustomIcon(app) {
                    try? store.remove(record.path)
                    continue
                }
                do {
                    if record.own == nil, try AppIconSource.fingerprint(of: app) != record.lightFingerprint {
                        record.state = .needsNewIcon
                        try store.save(record)
                        continue
                    }
                    try CustomIconWriter.apply(icns: shown, to: app)
                    restored.append(record.path)
                } catch {
                    continue
                }
            }
            return restored
        }
    }

    private func revert(_ record: AppRecord) throws {
        let app = URL(fileURLWithPath: record.path)
        if CustomIconWriter.isLampblackIcon(app) {
            try writing(record.path) { try CustomIconWriter.revert(app, restoring: previousIcon(record.previousIcon)) }
        }
        try store.remove(record.path)
    }

    /// The part of the app's stored icon that belongs on it in the current appearance, as an icon of
    /// its own, or nil when the app shows its own icon.
    private func shownIcon(_ record: AppRecord) throws -> Data? {
        try shownIcon(store.icon(record.icon), own: record.own)
    }

    private func shownIcon(_ icns: Data, own: AppRecord.Own?) throws -> Data? {
        let file = try IcnsFile(data: icns)
        if store.dark {
            guard let dark = file.darkSet else { throw IconServiceError.badIcon }
            return IcnsBuilder.icns(entries: dark.entries)
        }
        return own == .darkAndLight ? IcnsBuilder.icns(entries: file.entries) : nil
    }

    private func previousIcon(_ name: String?) throws -> PreviousIcon? {
        try name.map { PreviousIcon(resourceFork: try store.previous($0)) }
    }

    /// Runs a write to the bundle at `path`. App Management refuses notarized apps with EPERM, even
    /// to root, unless Lampblack has Full Disk Access.
    private func writing<T>(_ path: String, _ work: () throws -> T) throws -> T {
        do {
            return try work()
        } catch CustomIconError.xattr(_, EPERM) {
            throw IconServiceError.needsFullDiskAccess(path)
        }
    }

    /// The bundle's path, once it is known to be a real `.app` folder (not a link) directly in an
    /// allowed folder or one folder below it.
    private func checked(_ app: URL) throws -> String {
        let path = app.standardizedFileURL.path
        // attributesOfItem doesn't follow links, so a link to an app reads as a link here.
        let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
        guard app.pathExtension == "app", type == .typeDirectory else { throw IconServiceError.notAllowed(app.path) }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().resolvingSymlinksInPath()
        let allowed = allowedFolders.contains(parent.path) || allowedFolders.contains(parent.deletingLastPathComponent().path)
        guard allowed else { throw IconServiceError.notAllowed(app.path) }
        return path
    }
}
