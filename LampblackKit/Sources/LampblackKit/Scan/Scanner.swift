import CoreGraphics
import Foundation
import ImageIO

public enum AppStatus: Equatable, Sendable {
    /// Ships its own dark icon.
    case nativeDark
    /// Lampblack has a dark icon ready for it.
    case needsDark
    /// macOS already shows a dark icon for it in Dark: it darkens the icon itself, or the icon is a
    /// free-standing shape it sets whole on its dark plate.
    case alreadyFine
    /// The user set their own icon; left alone unless they opt in.
    case hasCustomIcon
    /// Already carries Lampblack's dark icon.
    case applied
    case failed(String)
}

public struct ScannedApp: @unchecked Sendable {
    public let url: URL
    public let status: AppStatus
    /// The dark icon Lampblack made, at `Scanner.previewPixels`, for `needsDark` apps.
    public let preview: CGImage?
    /// Why the dark icon shouldn't be applied without the user looking at it first.
    public let needsReview: String?

    init(url: URL, status: AppStatus, preview: CGImage? = nil, needsReview: String? = nil) {
        self.url = url
        self.status = status
        self.preview = preview
        self.needsReview = needsReview
    }

    public var name: String { FileManager.default.displayName(atPath: url.path) }
}

/// Finds the apps a user installed and sorts them by what their icon needs.
public struct Scanner: Sendable {
    public static let previewPixels = 256

    let cache: ScanCache?
    let plate: @Sendable () throws -> Plate
    /// `SystemDarkening.darkensIcon`; tests swap it for icons whose look they decide.
    let systemDarkens: @Sendable (URL) -> Bool?

    /// `plate` is asked for only when some app needs a dark icon generated, which the cache
    /// avoids for apps whose icon file hasn't changed since the last scan.
    public init(cache: ScanCache? = nil, plate: @escaping @Sendable () throws -> Plate) {
        self.init(cache: cache, plate: plate, systemDarkens: SystemDarkening.darkensIcon(of:))
    }

    init(cache: ScanCache? = nil, plate: @escaping @Sendable () throws -> Plate, systemDarkens: @escaping @Sendable (URL) -> Bool?) {
        self.cache = cache
        self.plate = plate
        self.systemDarkens = systemDarkens
    }

    public static var defaultFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    /// Apps in `folders` and one folder below them (vendor folders such as Utilities), sorted by name.
    /// Apple's own apps are left out: they all have dark icons, and many sit on the read-only system volume.
    /// Throws only when a dark icon had to be generated and the plate couldn't be captured.
    public func scan(folders: [URL] = Scanner.defaultFolders) throws -> [ScannedApp] {
        let apps = apps(in: folders)
        let known = cache?.load() ?? [:]
        // Reading a catalog takes tens of milliseconds and generating an icon far more, so apps are
        // looked at side by side.
        var steps = Self.concurrentMap(apps) { firstLook($0, known: known) }
        if steps.contains(where: { if case .generate = $0 { true } else { false } }) {
            let generator = DarkGenerator(plate: try plate())
            steps = Self.concurrentMap(Array(zip(apps, steps))) { app, step in
                guard case .generate(let stamp) = step else { return step }
                return generated(app, stamp: stamp, generator: generator)
            }
        }
        var results: [ScannedApp] = []
        var entries: [String: ScanCache.Entry] = [:]
        for case .done(let app, let entry) in steps {
            results.append(app)
            entries[app.url.path] = entry
        }
        cache?.save(entries)
        return results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private enum Step {
        /// An Apple app.
        case skip
        /// With what to cache for it.
        case done(ScannedApp, ScanCache.Entry?)
        /// Needs a dark icon generated; the app's stamp, if it has one.
        case generate(String?)
    }

    /// Everything short of generating a dark icon.
    private func firstLook(_ app: URL, known: [String: ScanCache.Entry]) -> Step {
        if Bundle(url: app)?.bundleIdentifier?.hasPrefix("com.apple.") ?? false { return .skip }
        let old = known[app.path]
        // The cached result stays for when the icon comes off: applied icons come off in Light.
        if CustomIconWriter.isLampblackIcon(app) { return .done(ScannedApp(url: app, status: .applied), old) }
        if CustomIconWriter.hasCustomIcon(app) { return .done(ScannedApp(url: app, status: .hasCustomIcon), old) }
        let stamp = AppIconSource.stamp(of: app)
        if let stamp, let old, old.stamp == stamp, let cached = Self.app(app, from: old) { return .done(cached, old) }
        do {
            if try NativeDarkDetector.hasDarkIcon(app) { return finished(app, .nativeDark, stamp: stamp) }
            switch systemDarkens(app) {
            case true?: return finished(app, .alreadyFine, stamp: stamp)
            case false?: return .generate(stamp)
            // Listing it as needing a dark icon could be wrong, so it isn't listed. Not cached:
            // the next scan asks again.
            case nil: return .done(ScannedApp(url: app, status: .failed("macOS didn't draw its icon")), nil)
            }
        } catch {
            return finished(app, .failed("\(error)"), stamp: stamp)
        }
    }

    private func generated(_ app: URL, stamp: String?, generator: DarkGenerator) -> Step {
        do {
            let dark = try generator.generate(light: AppIconSource.originalLightIcon(of: app))
            // A free-standing shape macOS sets on its dark plate itself, so `systemDarkens` caught it;
            // one that reaches here (art filling the whole tile, like Sourcetree) macOS leaves light.
            let preview = dark.image(pixels: Self.previewPixels)
            let entry = stamp.map {
                ScanCache.Entry(stamp: $0, kind: .needsDark, note: dark.needsReview, preview: preview.flatMap { try? IcnsBuilder.pngData($0) })
            }
            return .done(ScannedApp(url: app, status: .needsDark, preview: preview, needsReview: dark.needsReview), entry)
        } catch {
            return finished(app, .failed("\(error)"), stamp: stamp)
        }
    }

    private func finished(_ app: URL, _ status: AppStatus, stamp: String?) -> Step {
        let entry: ScanCache.Entry? = stamp.flatMap { stamp in
            switch status {
            case .nativeDark: ScanCache.Entry(stamp: stamp, kind: .nativeDark, note: nil, preview: nil)
            case .alreadyFine: ScanCache.Entry(stamp: stamp, kind: .alreadyFine, note: nil, preview: nil)
            case .failed(let why): ScanCache.Entry(stamp: stamp, kind: .failed, note: why, preview: nil)
            case .needsDark, .hasCustomIcon, .applied: nil
            }
        }
        return .done(ScannedApp(url: app, status: status), entry)
    }

    private static func app(_ url: URL, from entry: ScanCache.Entry) -> ScannedApp? {
        switch entry.kind {
        case .nativeDark: return ScannedApp(url: url, status: .nativeDark)
        case .alreadyFine: return ScannedApp(url: url, status: .alreadyFine)
        case .failed: return ScannedApp(url: url, status: .failed(entry.note ?? ""))
        case .needsDark:
            guard let png = entry.preview, let source = CGImageSourceCreateWithData(png as CFData, nil),
                  let preview = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            return ScannedApp(url: url, status: .needsDark, preview: preview, needsReview: entry.note)
        }
    }

    private static func concurrentMap<T, R>(_ items: [T], _ transform: (T) -> R) -> [R] {
        let results = Results<R>(count: items.count)
        DispatchQueue.concurrentPerform(iterations: items.count) { results.set($0, transform(items[$0])) }
        return results.values.map { $0! }
    }

    private final class Results<R>: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var values: [R?]
        init(count: Int) { values = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ value: R) { lock.withLock { values[index] = value } }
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
