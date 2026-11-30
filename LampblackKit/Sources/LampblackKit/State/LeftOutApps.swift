import Foundation

/// Apps the user reported a bad icon for and asked to leave out. Each is remembered with the stamp
/// of its icon file, so it comes back on its own once an update changes the icon.
public struct LeftOutApps {
    private let defaults: UserDefaults
    private let key: String
    private let stamp: (URL) -> String?

    public init(defaults: UserDefaults = .standard, key: String = "leftOutApps",
                stamp: @escaping (URL) -> String? = AppIconSource.stamp(of:)) {
        self.defaults = defaults
        self.key = key
        self.stamp = stamp
    }

    private var stored: [String: String] { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }

    public func leaveOut(_ app: URL) {
        guard let stamp = stamp(app) else { return }
        var all = stored
        all[app.path] = stamp
        defaults.set(all, forKey: key)
    }

    public func bringBack(_ app: URL) {
        var all = stored
        guard all.removeValue(forKey: app.path) != nil else { return }
        defaults.set(all, forKey: key)
    }

    /// The left-out apps among `apps`. Forgets apps whose icon changed and apps that are gone.
    public func prune(keeping apps: [URL]) -> Set<String> {
        let all = stored
        guard !all.isEmpty else { return [] }
        let installed = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let kept = all.filter { path, saved in installed[path].map { stamp($0) == saved } ?? false }
        if kept.count != all.count { defaults.set(kept, forKey: key) }
        return Set(kept.keys)
    }
}
