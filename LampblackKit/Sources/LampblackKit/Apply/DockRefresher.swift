import AppKit
import Foundation

/// The Dock keeps its own copy of every icon it has drawn and doesn't notice custom icons change.
/// After a batch of applies or reverts, its cache is deleted and the Dock restarted, once.
/// Runs as the user: the cache lives in their own cache folder.
public enum DockRefresher {
    public static func refresh() {
        if let cache = userCacheFolder() {
            try? FileManager.default.removeItem(at: cache.appendingPathComponent("com.apple.dock.iconcache"))
        }
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["Dock"]
        try? killall.run()
        killall.waitUntilExit()
    }

    /// Whether any of the apps at `paths` has a tile in the Dock: kept there, or running.
    /// Restarting the Dock makes it flicker, so it's only worth it when one does.
    @MainActor
    public static func showsAny(of paths: [String]) -> Bool {
        let wanted = Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL?.standardizedFileURL.path }
        return !wanted.isDisjoint(with: keptApps + running)
    }

    /// Paths of the apps kept in the Dock, in its order.
    public static var keptApps: [String] {
        let tiles = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        return tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any], let file = data["file-data"] as? [String: Any],
                  let string = file["_CFURLString"] as? String, let url = URL(string: string) else { return nil }
            return url.standardizedFileURL.path
        }
    }

    /// `getconf DARWIN_USER_CACHE_DIR`.
    static func userCacheFolder() -> URL? {
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, length) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
    }
}
