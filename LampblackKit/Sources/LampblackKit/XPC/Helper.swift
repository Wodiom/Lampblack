import Foundation

/// Names and code-signing rules the app and the privileged helper use to find and trust each other.
public enum HelperIdentity {
    public static let teamID = "V8K8L3ZSD5"
    public static let appBundleID = "com.magicelklabs.lampblack"
    /// The helper's launchd label, Mach service name and signing identifier.
    public static let helperID = "com.magicelklabs.lampblack.helper"
    /// The launchd plist in the app's `Contents/Library/LaunchDaemons`.
    public static let plistName = "\(helperID).plist"

    /// Only Lampblack itself, signed by Magicelk Labs, may ask the helper for anything.
    public static let appRequirement = requirement(identifier: appBundleID)
    /// The app only talks to a helper signed the same way.
    public static let helperRequirement = requirement(identifier: helperID)

    static func requirement(identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
    }
}

/// What the app can ask the helper to do. Errors come back as text: they are only shown to the user.
/// `blocked` says macOS App Management stopped the helper, so the app has to write the icon itself.
@objc public protocol HelperProtocol {
    func apply(path: String, icns: Data, reply: @escaping @Sendable (_ error: String?, _ blocked: Bool) -> Void)
    func revert(path: String, reply: @escaping @Sendable (_ error: String?, _ blocked: Bool) -> Void)
    /// Replies with the apps that failed, and why.
    func revertAll(reply: @escaping @Sendable ([String: String]) -> Void)
    /// Replies with JSON-encoded `[HelperRecord]`.
    func status(reply: @escaping @Sendable (Data) -> Void)
    /// Records an icon the app wrote itself; `previous` is the resource fork of the user's icon it replaced.
    func record(path: String, icns: Data, previous: Data?, reply: @escaping @Sendable (String?) -> Void)
    /// The resource fork of the user's icon to put back on revert, if Lampblack replaced one.
    func previousIcon(path: String, reply: @escaping @Sendable (Data?, String?) -> Void)
}

/// An app the helper looks after, as the app sees it.
public struct HelperRecord: Codable, Equatable, Sendable {
    public let path: String
    public let state: AppRecord.State

    public init(path: String, state: AppRecord.State) {
        self.path = path
        self.state = state
    }
}

/// The helper's side: accepts connections from the app and runs their requests on an `IconService`.
public final class HelperListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let service: IconService
    private let callerRequirement: String?

    /// `callerRequirement` is checked on every connection; nil accepts anyone (tests only).
    public init(service: IconService, callerRequirement: String?) {
        self.service = service
        self.callerRequirement = callerRequirement
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        if let callerRequirement { connection.setCodeSigningRequirement(callerRequirement) }
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = Exported(service: service)
        connection.resume()
        return true
    }

    private final class Exported: NSObject, HelperProtocol, @unchecked Sendable {
        let service: IconService
        init(service: IconService) { self.service = service }

        func apply(path: String, icns: Data, reply: @escaping @Sendable (String?, Bool) -> Void) {
            Self.reply(reply) { try service.apply(app: URL(fileURLWithPath: path), icns: icns) }
        }

        func revert(path: String, reply: @escaping @Sendable (String?, Bool) -> Void) {
            Self.reply(reply) { try service.revert(app: URL(fileURLWithPath: path)) }
        }

        func revertAll(reply: @escaping @Sendable ([String: String]) -> Void) {
            reply(service.revertAll())
        }

        func status(reply: @escaping @Sendable (Data) -> Void) {
            let records = service.records.map { HelperRecord(path: $0.path, state: $0.state) }
            reply((try? JSONEncoder().encode(records)) ?? Data("[]".utf8))
        }

        func record(path: String, icns: Data, previous: Data?, reply: @escaping @Sendable (String?) -> Void) {
            reply(Self.run {
                try service.record(app: URL(fileURLWithPath: path), icns: icns, previous: previous.map(PreviousIcon.init))
            })
        }

        func previousIcon(path: String, reply: @escaping @Sendable (Data?, String?) -> Void) {
            do {
                reply(try service.previousIcon(app: URL(fileURLWithPath: path))?.resourceFork, nil)
            } catch {
                reply(nil, "\(error)")
            }
        }

        private static func reply(_ reply: (String?, Bool) -> Void, _ work: () throws -> Void) {
            do {
                try work()
                reply(nil, false)
            } catch {
                if case IconServiceError.blocked = error { reply("\(error)", true) } else { reply("\(error)", false) }
            }
        }

        private static func run(_ work: () throws -> Void) -> String? {
            do {
                try work()
                return nil
            } catch {
                return "\(error)"
            }
        }
    }
}

public enum HelperClientError: Error, Equatable, CustomStringConvertible {
    /// The helper isn't installed, isn't approved, or turned the app away.
    case unreachable(String)
    case failed(String)
    /// macOS App Management stopped both the helper and Lampblack itself.
    case needsAppManagement(String)
    /// A notarized app that belongs to the system: App Management stops the helper, and Lampblack
    /// itself can't write to it. Nothing can change its icon.
    case protected(String)

    public var description: String {
        switch self {
        case .unreachable(let why): "Lampblack's helper couldn't be reached: \(why)"
        case .failed(let why): why
        case .needsAppManagement(let path):
            "macOS protects \(FileManager.default.displayName(atPath: path)). Turn on Lampblack in System Settings › Privacy & Security › App Management, then try again."
        case .protected(let path):
            "macOS doesn't let any app change the icon of \(FileManager.default.displayName(atPath: path)), because it was installed for all users and is protected."
        }
    }
}

/// The app's side of the connection.
public final class HelperClient: @unchecked Sendable {
    private let connection: NSXPCConnection

    /// Connects to the installed helper, and only if it is signed as Lampblack's helper.
    public convenience init() {
        let connection = NSXPCConnection(machServiceName: HelperIdentity.helperID, options: .privileged)
        connection.setCodeSigningRequirement(HelperIdentity.helperRequirement)
        self.init(connection: connection)
    }

    /// Connects to a listener in this process (tests).
    public convenience init(endpoint: NSXPCListenerEndpoint) {
        self.init(connection: NSXPCConnection(listenerEndpoint: endpoint))
    }

    private init(connection: NSXPCConnection) {
        self.connection = connection
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.resume()
    }

    deinit { connection.invalidate() }

    /// Sets the icon through the helper. When macOS App Management stops the helper, this process
    /// writes it (it runs as the user, who can allow Lampblack in App Management), and the helper
    /// records it.
    public func apply(app: URL, icns: Data) async throws {
        let blocked = try check(await call { helper, done in helper.apply(path: app.path, icns: icns) { done(Reply($0, $1)) } })
        guard blocked else { return }
        // Re-applying over Lampblack's own icon must keep the user's icon from before the first apply.
        let wasOurs = CustomIconWriter.isLampblackIcon(app)
        let replaced = try writeHere(app) { try CustomIconWriter.apply(icns: icns, to: app) }
        try check(await call { helper, done in
            helper.record(path: app.path, icns: icns, previous: wasOurs ? nil : replaced?.resourceFork, reply: done)
        })
    }

    public func revert(app: URL) async throws {
        let blocked = try check(await call { helper, done in helper.revert(path: app.path) { done(Reply($0, $1)) } })
        guard blocked else { return }
        let (fork, error) = try await call { helper, done in helper.previousIcon(path: app.path) { done(PreviousReply($0, $1)) } }.values
        try check(error)
        try writeHere(app) { try CustomIconWriter.revert(app, restoring: fork.map(PreviousIcon.init)) }
        // The icon is gone now, so the helper only forgets the app.
        try check(await call { helper, done in helper.revert(path: app.path) { done(Reply($0, $1)) } })
    }

    /// Returns the apps that failed, and why.
    public func revertAll() async throws -> [String: String] {
        try await call { helper, done in helper.revertAll(reply: done) }
    }

    public func status() async throws -> [HelperRecord] {
        let data = try await call { helper, done in helper.status(reply: done) }
        return try JSONDecoder().decode([HelperRecord].self, from: data)
    }

    /// Runs a write to the bundle in this process.
    @discardableResult
    private func writeHere<T>(_ app: URL, _ work: () throws -> T) throws -> T {
        do {
            return try work()
        } catch CustomIconError.xattr(_, EPERM) {
            throw HelperClientError.needsAppManagement(app.path)
        } catch CustomIconError.xattr(_, EACCES) {
            // Belongs to root, and macOS refuses the helper even an ACL on it.
            throw HelperClientError.protected(app.path)
        }
    }

    private struct Reply: Sendable {
        let error: String?
        let blocked: Bool
        init(_ error: String?, _ blocked: Bool) { (self.error, self.blocked) = (error, blocked) }
    }

    private struct PreviousReply: Sendable {
        let fork: Data?
        let error: String?
        init(_ fork: Data?, _ error: String?) { (self.fork, self.error) = (fork, error) }
        var values: (Data?, String?) { (fork, error) }
    }

    /// Throws an error the helper sent back; returns whether App Management blocked it.
    @discardableResult
    private func check(_ reply: Reply) throws -> Bool {
        if reply.blocked { return true }
        try check(reply.error)
        return false
    }

    private func check(_ error: String?) throws {
        if let error { throw HelperClientError.failed(error) }
    }

    private func call<T: Sendable>(_ send: (HelperProtocol, @escaping @Sendable (T) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(throwing: HelperClientError.unreachable(error.localizedDescription))
            }
            guard let helper = proxy as? HelperProtocol else {
                continuation.resume(throwing: HelperClientError.unreachable("unexpected proxy"))
                return
            }
            send(helper) { continuation.resume(returning: $0) }
        }
    }
}
