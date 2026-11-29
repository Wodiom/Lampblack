import Foundation

public enum AppStatus: Equatable, Sendable {
    /// Ships its own dark icon.
    case nativeDark
    /// Lampblack has a dark icon ready for it.
    case needsDark
    /// A free-standing shape macOS already shows well in Dark.
    case alreadyFine
    /// The user set their own icon; left alone unless they opt in.
    case hasCustomIcon
    /// Already carries Lampblack's dark icon.
    case applied
    case failed(String)
}

public struct ScannedApp: Sendable {
    public let url: URL
    public let status: AppStatus
    /// The generated icon, for `needsDark` apps.
    public let dark: DarkIcon?

    public var name: String { FileManager.default.displayName(atPath: url.path) }
}

/// Finds the apps a user installed and sorts them by what their icon needs.
public struct Scanner: Sendable {
    let generator: DarkGenerator

    public init(generator: DarkGenerator) { self.generator = generator }

    public static var defaultFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    /// Apps in `folders` and one folder below them (vendor folders such as Utilities), sorted by name.
    /// Apple's own apps are left out: they all have dark icons, and many sit on the read-only system volume.
    public func scan(folders: [URL] = Scanner.defaultFolders) -> [ScannedApp] {
        let apps = apps(in: folders)
        // Each app takes tens of milliseconds to generate, so they are classified side by side.
        let results = Results(count: apps.count)
        DispatchQueue.concurrentPerform(iterations: apps.count) { results.set($0, classify(apps[$0])) }
        return results.values.compactMap { $0 }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var values: [ScannedApp?]
        init(count: Int) { values = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ value: ScannedApp?) { lock.withLock { values[index] = value } }
    }

    public func classify(_ app: URL) -> ScannedApp? {
        let bundle = Bundle(url: app)
        if bundle?.bundleIdentifier?.hasPrefix("com.apple.") ?? false { return nil }
        if CustomIconWriter.isLampblackIcon(app) { return ScannedApp(url: app, status: .applied, dark: nil) }
        if CustomIconWriter.hasCustomIcon(app) { return ScannedApp(url: app, status: .hasCustomIcon, dark: nil) }
        do {
            if try NativeDarkDetector.hasDarkIcon(app) { return ScannedApp(url: app, status: .nativeDark, dark: nil) }
            let dark = try generator.generate(light: AppIconSource.originalLightIcon(of: app))
            if dark.keepsSystemLook { return ScannedApp(url: app, status: .alreadyFine, dark: nil) }
            return ScannedApp(url: app, status: .needsDark, dark: dark)
        } catch {
            return ScannedApp(url: app, status: .failed("\(error)"), dark: nil)
        }
    }

    private func apps(in folders: [URL]) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        for folder in folders {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
                if item.pathExtension == "app" {
                    found.append(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let inner = (try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                    found += inner.filter { $0.pathExtension == "app" }
                }
            }
        }
        return found
    }
}
