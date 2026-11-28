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

    /// `getconf DARWIN_USER_CACHE_DIR`.
    static func userCacheFolder() -> URL? {
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, length) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
    }
}
