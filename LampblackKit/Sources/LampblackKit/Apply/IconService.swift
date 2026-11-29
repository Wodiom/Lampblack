import Foundation

public enum IconServiceError: Error, Equatable, CustomStringConvertible {
    /// Not an app bundle in one of the folders Lampblack looks after.
    case notAllowed(String)
    case badIcon
    case notApplied(String)
    case failed(String)
    /// macOS App Management stopped the write: the app is notarized, and only an app the user
    /// allowed in Privacy & Security › App Management may change it. The helper can't be allowed.
    case blocked(String)

    public var description: String {
        switch self {
        case .notAllowed(let path): "\(path) isn't an app in the Applications folders."
        case .badIcon: "The icon data isn't an icns file."
        case .notApplied(let path): "\(path) doesn't have a Lampblack icon."
        case .failed(let why): why
        case .blocked(let path): "macOS App Management protects \(path)."
        }
    }
}

/// Applies and reverts Lampblack icons and remembers them, so they can be put back after an app
/// update and reverted later, even across restarts. The privileged helper runs one of these.
/// Calls are serialized, so the helper's XPC connections and its folder watcher can share it.
public final class IconService: @unchecked Sendable {
    private let store: StateStore
    private let allowedFolders: [String]
    private let lock = NSLock()

    /// `stateFolder` holds the records; only apps in `allowedFolders` (or one folder below) are touched.
    public init(stateFolder: URL, allowedFolders: [URL]) throws {
        store = try StateStore(folder: stateFolder)
        self.allowedFolders = allowedFolders.map { $0.resolvingSymlinksInPath().path }
    }

    /// `/Applications` and every user's `~/Applications`.
    public static var systemFolders: [URL] {
        let users = (try? FileManager.default.contentsOfDirectory(atPath: "/Users")) ?? []
        return [URL(fileURLWithPath: "/Applications")]
            + users.filter { !$0.hasPrefix(".") }.map { URL(fileURLWithPath: "/Users/\($0)/Applications") }
    }

    public var records: [AppRecord] { lock.withLock { store.records } }

    public func apply(app: URL, icns: Data) throws {
        try lock.withLock {
            let path = try checked(app)
            guard (try? IcnsFile(data: icns)) != nil else { throw IconServiceError.badIcon }
            let fingerprint = try AppIconSource.fingerprint(of: app)
            let existing = store.record(for: path)
            // Re-applying over Lampblack's own icon must keep the user's icon from before the first apply.
            let wasOurs = CustomIconWriter.isLampblackIcon(app)
            let replaced = try writing(path) { try CustomIconWriter.apply(icns: icns, to: app) }
            let previous = try wasOurs ? existing?.previousIcon : replaced.map { try store.storePrevious($0.resourceFork) }
            try store.save(AppRecord(path: path, bundleID: Bundle(url: app)?.bundleIdentifier, lightFingerprint: fingerprint,
                                     icon: store.storeIcon(icns), previousIcon: previous ?? existing?.previousIcon, state: .applied))
        }
    }

    /// Remembers an icon the app wrote itself after `apply` was blocked. `previous` is the user's
    /// own custom icon that the app's write replaced, if it replaced one.
    public func record(app: URL, icns: Data, previous: PreviousIcon?) throws {
        try lock.withLock {
            let path = try checked(app)
            guard (try? IcnsFile(data: icns)) != nil else { throw IconServiceError.badIcon }
            guard CustomIconWriter.isLampblackIcon(app) else { throw IconServiceError.notApplied(path) }
            let existing = store.record(for: path)
            let stored = try previous.map { try store.storePrevious($0.resourceFork) }
            try store.save(AppRecord(path: path, bundleID: Bundle(url: app)?.bundleIdentifier,
                                     lightFingerprint: AppIconSource.fingerprint(of: app), icon: store.storeIcon(icns),
                                     previousIcon: stored ?? existing?.previousIcon, state: .applied))
        }
    }

    /// The user's own custom icon Lampblack replaced on `app`, for the app to put back when it reverts itself.
    public func previousIcon(app: URL) throws -> PreviousIcon? {
        try lock.withLock {
            let path = app.standardizedFileURL.path
            guard let record = store.record(for: path) else { throw IconServiceError.notApplied(path) }
            return try record.previousIcon.map { PreviousIcon(resourceFork: try store.previous($0)) }
        }
    }

    /// Runs a write to the bundle at `path`, telling an App Management refusal apart from other failures.
    private func writing<T>(_ path: String, _ work: () throws -> T) throws -> T {
        do {
            return try work()
        } catch CustomIconError.xattr(_, EPERM) {
            throw IconServiceError.blocked(path)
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

    /// Puts Lampblack icons back on apps that lost them, which is what an app update does. When the
    /// update brought a new light icon, the old dark icon is left off and the record waits for a new
    /// one. Returns the paths it re-applied.
    @discardableResult
    public func reconcile() -> [String] {
        lock.withLock {
            var restored: [String] = []
            for var record in store.records where record.state == .applied {
                let app = URL(fileURLWithPath: record.path)
                guard FileManager.default.fileExists(atPath: record.path), !CustomIconWriter.isLampblackIcon(app) else { continue }
                // The user set an icon of their own after Lampblack's: theirs wins.
                if CustomIconWriter.hasCustomIcon(app) {
                    try? store.remove(record.path)
                    continue
                }
                do {
                    guard try AppIconSource.fingerprint(of: app) == record.lightFingerprint else {
                        record.state = .needsNewIcon
                        try store.save(record)
                        continue
                    }
                    try CustomIconWriter.apply(icns: store.icon(record.icon), to: app)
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
            let previous = try record.previousIcon.map { PreviousIcon(resourceFork: try store.previous($0)) }
            try writing(record.path) { try CustomIconWriter.revert(app, restoring: previous) }
        }
        try store.remove(record.path)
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
