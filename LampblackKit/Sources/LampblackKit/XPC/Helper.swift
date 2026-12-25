import Foundation

/// Names and code-signing rules the app and the privileged helper use to find and trust each other.
public enum HelperIdentity {
    public static let teamID = "V8K8L3ZSD5"
    public static let appBundleID = "com.wodiom.lampblack"
    /// The helper's launchd label, Mach service name and signing identifier.
    public static let helperID = "com.wodiom.lampblack.helper"
    /// The launchd plist in the app's `Contents/Library/LaunchDaemons`.
    public static let plistName = "\(helperID).plist"

    /// Only Lampblack itself, signed by our team, may ask the helper for anything.
    public static let appRequirement = requirement(identifier: appBundleID)
    /// The app only talks to a helper signed the same way.
    public static let helperRequirement = requirement(identifier: helperID)

    static func requirement(identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
    }
}

/// What the app can ask the helper to do. Errors come back as text: they are only shown to the user.
@objc public protocol HelperProtocol {
    /// `own` is the raw value of `AppRecord.Own` when the user brought the icon.
    func apply(path: String, icns: Data, own: String?, reply: @escaping @Sendable (String?) -> Void)
    func revert(path: String, reply: @escaping @Sendable (String?) -> Void)
    /// Replies with the apps that failed, and why.
    func revertAll(reply: @escaping @Sendable ([String: String]) -> Void)
    /// Replies with JSON-encoded `[HelperRecord]`.
    func status(reply: @escaping @Sendable (Data) -> Void)
    /// Switches every app to the icon for the appearance; replies with the apps whose icon changed.
    func setAppearance(dark: Bool, reply: @escaping @Sendable ([String]) -> Void)
}

/// An app the helper looks after, as the app sees it.
public struct HelperRecord: Codable, Equatable, Sendable {
    public let path: String
    public let state: AppRecord.State
    public let own: AppRecord.Own?
    /// Name of the applied icns in `IconService.iconsFolder`. nil from a helper older than the app, which
    /// keeps running for a moment after an update.
    public let icon: String?

    public init(path: String, state: AppRecord.State, own: AppRecord.Own? = nil, icon: String? = nil) {
        self.path = path
        self.state = state
        self.own = own
        self.icon = icon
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

        func apply(path: String, icns: Data, own: String?, reply: @escaping @Sendable (String?) -> Void) {
            reply(Self.run { try service.apply(app: URL(fileURLWithPath: path), icns: icns, own: own.flatMap(AppRecord.Own.init)) })
        }

        func revert(path: String, reply: @escaping @Sendable (String?) -> Void) {
            reply(Self.run { try service.revert(app: URL(fileURLWithPath: path)) })
        }

        func revertAll(reply: @escaping @Sendable ([String: String]) -> Void) {
            reply(service.revertAll())
        }

        func status(reply: @escaping @Sendable (Data) -> Void) {
            let records = service.records.map { HelperRecord(path: $0.path, state: $0.state, own: $0.own, icon: $0.icon) }
            reply((try? JSONEncoder().encode(records)) ?? Data("[]".utf8))
        }

        func setAppearance(dark: Bool, reply: @escaping @Sendable ([String]) -> Void) {
            reply((try? service.setAppearance(dark: dark)) ?? [])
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

    public var description: String {
        switch self {
        case .unreachable(let why): "Lampblack's helper couldn't be reached: \(why)"
        case .failed(let why): why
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

    public func apply(app: URL, icns: Data, own: AppRecord.Own? = nil) async throws {
        try check(await call { helper, done in helper.apply(path: app.path, icns: icns, own: own?.rawValue, reply: done) })
    }

    public func revert(app: URL) async throws {
        try check(await call { helper, done in helper.revert(path: app.path, reply: done) })
    }

    /// Returns the apps that failed, and why.
    public func revertAll() async throws -> [String: String] {
        try await call { helper, done in helper.revertAll(reply: done) }
    }

    public func status() async throws -> [HelperRecord] {
        let data = try await call { helper, done in helper.status(reply: done) }
        return try JSONDecoder().decode([HelperRecord].self, from: data)
    }

    /// Returns the apps whose icon changed.
    public func setAppearance(dark: Bool) async throws -> [String] {
        try await call { helper, done in helper.setAppearance(dark: dark, reply: done) }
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
