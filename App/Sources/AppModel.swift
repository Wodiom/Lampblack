import AppKit
import LampblackKit
import Observation
import os
import ServiceManagement

/// An app as the window shows it.
struct AppItem: Identifiable {
    let url: URL
    let name: String
    /// The icon macOS draws for it right now, in the current appearance.
    let current: NSImage
    /// The dark icon Lampblack made, for apps it can apply to.
    var preview: NSImage?
    /// Why the dark icon shouldn't be applied without the user looking at it first.
    var review: String?
    /// The light half of the icns, when it isn't the app's own icon (a custom icon the user included).
    var light: CGImage?
    /// Reported as a bad icon and left out until its icon changes: never checked or applied automatically.
    var leftOut = false
    /// Applied with an icon the user brought.
    var own = false

    var id: String { url.path }

    static func preview(_ image: CGImage?) -> NSImage? {
        image.map { NSImage(cgImage: $0, size: NSSize(width: 128, height: 128)) }
    }
}

enum AppGroup: String, CaseIterable, Identifiable {
    case ready, applied, custom, alreadyDark
    var id: Self { self }

    var title: String {
        switch self {
        case .ready: "Ready"
        case .applied: "Applied"
        case .custom: "Custom Icons"
        case .alreadyDark: "Already Dark"
        }
    }
}

@MainActor @Observable
final class AppModel {
    enum HelperState: Equatable {
        case notRegistered, needsApproval, ready
    }

    static let shared = AppModel()

    private(set) var helper: HelperState = .notRegistered
    /// The helper writes into notarized apps only while Lampblack has Full Disk Access, so the app
    /// can't be used without it.
    private(set) var fullDiskAccess = false
    private(set) var scanning = false
    private(set) var working = false
    private(set) var groups: [AppGroup: [AppItem]] = [:]
    var selected: Set<String> = []
    /// Why the last apply or revert failed, per app.
    private(set) var errors: [String: String] = [:]
    /// Set when the helper couldn't be reached at all.
    var alert: String?
    let leftOutApps = LeftOutApps()
    /// The app whose Report Bad Icon sheet is open, and the group it was opened from.
    var reporting: (item: AppItem, group: AppGroup)?
    /// The app whose Use Your Own Icon sheet is open, and an image dropped on its tile to start with.
    var bringingIcon: (item: AppItem, dropped: URL?)?
    let license = LicenseManager(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(HelperIdentity.appBundleID))

    var autoApply: Bool {
        didSet {
            UserDefaults.standard.set(autoApply, forKey: Keys.autoApply)
            Background.shared.update(enabled: autoApply)
        }
    }

    private enum Keys {
        static let autoApply = "autoApply"
        static let seenApps = "seenApps"
    }

    private let daemon = SMAppService.daemon(plistName: HelperIdentity.plistName)
    private let client = HelperClient()
    /// The captured plate and the last scan's results, so launches skip the slow parts.
    private nonisolated static let cacheFolder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(HelperIdentity.appBundleID)

    private init() {
        autoApply = UserDefaults.standard.bool(forKey: Keys.autoApply)
        refreshHelper()
        refreshFullDiskAccess()
    }

    func items(_ group: AppGroup) -> [AppItem] { groups[group] ?? [] }

    var selectedCount: Int { items(.ready).filter { selected.contains($0.id) }.count }

    // MARK: Helper

    func refreshHelper() {
        helper = switch daemon.status {
        case .enabled: .ready
        case .requiresApproval: .needsApproval
        default: .notRegistered
        }
    }

    /// Registers the helper and waits until the user allows it in System Settings.
    func installHelper() async {
        do {
            try daemon.register()
        } catch {
            // Registering throws while approval is pending; the status says what to do.
        }
        refreshHelper()
        if helper == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
        while helper == .needsApproval {
            try? await Task.sleep(for: .seconds(1))
            refreshHelper()
        }
        if helper == .ready { await helperReady() }
    }

    /// Once the helper runs, Lampblack starts at login to keep icons in step with the appearance.
    func helperReady() async {
        Background.shared.startAtLogin()
        await appearanceChanged()
    }

    // MARK: Appearance

    /// Whether Lampblack's dark icons belong on screen: macOS draws app icons in the Dark "Icon &
    /// widget style" from Appearance settings, separate from Light/Dark mode. Default is light (no
    /// value stored), Dark is dark when set to Always (`RegularDark`) and follows Light/Dark mode
    /// when set to Auto (`RegularAutomatic`). Clear and Tinted store `Clear…` and `Tinted…` with the
    /// same suffixes; there macOS turns every app's own icon to glass or tints it, but draws a custom
    /// icon exactly as it is, so Lampblack's icons come off and macOS draws its own.
    static var iconsAreDark: Bool {
        let theme = UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme") ?? ""
        guard theme.hasPrefix("Regular") else { return false }
        if theme.hasSuffix("Dark") { return true }
        if theme.hasSuffix("Automatic") { return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
        return false
    }

    private static let log = Logger(subsystem: "com.wodiom.lampblack", category: "appearance")

    /// The Dock only draws the first image of a custom icon, so while macOS shows dark icons apps
    /// carry their dark icon alone, and otherwise Lampblack's icons come off. The Dock rereads icons
    /// only when it restarts, so it's restarted when one of the changed apps is in it.
    func appearanceChanged() async {
        let dark = Self.iconsAreDark
        Self.log.info("Icon appearance: \(dark ? "dark" : "light", privacy: .public), helper ready: \(self.helper == .ready, privacy: .public)")
        guard helper == .ready, license.isLicensed else { return }
        let changed: [String]
        do {
            changed = try await client.setAppearance(dark: dark)
        } catch {
            Self.log.error("Switching icons failed: \(error, privacy: .public)")
            return
        }
        guard !changed.isEmpty else { return }
        if DockRefresher.showsAny(of: changed) { DockRefresher.refresh() }
        // Switching to dark icons may have found apps that updated to a new icon in the meantime.
        await rescan()
    }

    /// The helper is credited to Lampblack, so it can write into notarized apps once Lampblack has
    /// Full Disk Access. That's stored system-wide, where a daemon can use it. App Management is
    /// stored per user, so it can't.
    func refreshFullDiskAccess() {
        // Only Full Disk Access lets a process open the system's privacy database.
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        fullDiskAccess = fd >= 0
        if fd >= 0 { close(fd) }
    }

    /// Opens Full Disk Access in System Settings and waits until the user turns Lampblack on.
    func requestFullDiskAccess() async {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        while !fullDiskAccess {
            try? await Task.sleep(for: .seconds(1))
            refreshFullDiskAccess()
        }
    }

    // MARK: Scanning

    func scan() async {
        guard !scanning else { return }
        scanning = true
        let folder = Self.cacheFolder
        let scanned = await Task.detached(priority: .userInitiated) { () -> [ScannedApp]? in
            let cache = ScanCache(file: folder.appendingPathComponent("scan.plist"))
            return try? Scanner(cache: cache, plate: { try PlateCapture.cached(in: folder) }).scan()
        }.value
        guard let results = scanned else {
            scanning = false
            alert = "Lampblack couldn't read the system's dark icon style."
            return
        }
        let records = helper == .ready ? (try? await client.status()) ?? [] : []
        sort(results, records: records)
        rememberInstalledApps()
        scanning = false
        await refreshUpdatedApps(records)
    }

    /// `records` are the apps the helper looks after. In Light mode they show their own icon, so the
    /// scan alone would list them as needing one.
    private func sort(_ results: [ScannedApp], records: [HelperRecord]) {
        let leftOut = leftOutApps.prune(keeping: results.map(\.url))
        let applied = Set(records.filter { $0.state == .applied }.map(\.path))
        let own = Set(records.filter { $0.own != nil }.map(\.path))
        var groups: [AppGroup: [AppItem]] = [:]
        for app in results {
            var item = AppItem(url: app.url, name: app.url.deletingPathExtension().lastPathComponent,
                               current: Self.shownIcon(app.url), preview: AppItem.preview(app.preview), review: app.needsReview)
            item.leftOut = leftOut.contains(item.id)
            item.own = own.contains(item.id)
            let group: AppGroup? = if applied.contains(app.url.path) { .applied } else {
                switch app.status {
                case .needsDark: .ready
                case .applied: .applied
                case .hasCustomIcon: .custom
                case .nativeDark, .alreadyFine: .alreadyDark
                case .failed: nil
                }
            }
            if let group { groups[group, default: []].append(item) }
        }
        // Keep choices across rescans; new apps start checked unless their icon needs a look or was reported.
        let seen = Set(self.groups[.ready]?.map(\.id) ?? [])
        for item in groups[.ready] ?? [] {
            if item.leftOut {
                selected.remove(item.id)
            } else if !seen.contains(item.id) && item.review == nil {
                selected.insert(item.id)
            }
        }
        self.groups = groups
    }

    /// Icon Services hands out an image that draws in whatever appearance the view asks for, and
    /// SwiftUI asks for Light. Drawn here in the app's appearance, it matches the Dock.
    private static func shownIcon(_ app: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        let image = NSImage(size: NSSize(width: 128, height: 128))
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            icon.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
            NSGraphicsContext.restoreGraphicsState()
            rep.size = image.size
            image.addRepresentation(rep)
        }
        return image
    }

    /// Apps the user gave a dark icon that an update replaced with a new light icon get a new dark icon.
    private func refreshUpdatedApps(_ records: [HelperRecord]) async {
        let updated = Set(records.filter { $0.state == .needsNewIcon }.map(\.path))
        // Apps that just failed are left for the user, or this would retry them on every rescan.
        let due = items(.ready).filter { updated.contains($0.id) && $0.review == nil && !$0.leftOut && errors[$0.id] == nil }
        guard !due.isEmpty else { return }
        await apply(due)
    }

    // MARK: Applying

    func applySelected() async {
        await apply(items(.ready).filter { selected.contains($0.id) })
    }

    /// Generates and applies dark icons through the helper, refreshes the Dock once, and rescans.
    /// Returns the apps that got one.
    @discardableResult
    func apply(_ items: [AppItem]) async -> [AppItem] {
        guard !items.isEmpty, license.isLicensed else { return [] }
        working = true
        defer { working = false }
        let folder = Self.cacheFolder
        guard let plate = try? await Task.detached(operation: { try PlateCapture.cached(in: folder) }).value else {
            alert = "Lampblack couldn't read the system's dark icon style."
            return []
        }
        let generator = DarkGenerator(plate: plate)
        var done: [AppItem] = []
        for item in items {
            do {
                let url = item.url
                let given = item.light
                let icns = try await Task.detached { () throws -> Data in
                    let light = try given ?? AppIconSource.originalLightIcon(of: url)
                    return try generator.generate(light: light).icns(light: light)
                }.value
                try await client.apply(app: item.url, icns: icns)
                errors[item.id] = nil
                selected.remove(item.id)
                done.append(item)
            } catch {
                if !note(error, for: item) { break }
            }
        }
        refreshDock(for: done.map(\.id))
        await rescan()
        return done
    }

    func revert(_ items: [AppItem]) async {
        working = true
        defer { working = false }
        var reverted: [String] = []
        for item in items {
            do {
                try await client.revert(app: item.url)
                errors[item.id] = nil
                reverted.append(item.id)
            } catch {
                if !note(error, for: item) { break }
            }
        }
        refreshDock(for: reverted)
        await rescan()
    }

    func revertAll() async {
        working = true
        defer { working = false }
        let all = items(.applied).map(\.id)
        do {
            let failed = try await client.revertAll()
            for (path, why) in failed { errors[path] = why }
            refreshDock(for: all.filter { failed[$0] == nil })
        } catch {
            alert = "\(error)"
        }
        await rescan()
    }

    /// Lampblack's icons are only on apps while macOS shows dark icons; otherwise applying or
    /// reverting changes nothing the Dock shows.
    private func refreshDock(for paths: [String]) {
        if Self.iconsAreDark, DockRefresher.showsAny(of: paths) { DockRefresher.refresh() }
    }

    /// Builds a dark icon from the user's own custom icon and moves the app to Ready.
    func include(_ item: AppItem) async {
        let url = item.url
        let folder = Self.cacheFolder
        do {
            let (light, dark) = try await Task.detached { () throws -> (CGImage, DarkIcon) in
                let light = try AppIconSource.customLightIcon(of: url)
                return (light, try DarkGenerator(plate: PlateCapture.cached(in: folder)).generate(light: light))
            }.value
            var included = item
            included.light = light
            included.preview = AppItem.preview(dark.image(pixels: Scanner.previewPixels))
            included.review = dark.needsReview
            groups[.custom]?.removeAll { $0.id == item.id }
            groups[.ready, default: []].append(included)
            selected.insert(item.id)
        } catch {
            errors[item.id] = "\(error)"
        }
    }

    /// The plates an icon the user brings can be set on: dark, then light.
    func ownIconPlates() async -> (dark: Plate, light: Plate)? {
        let folder = Self.cacheFolder
        return try? await Task.detached(priority: .userInitiated) {
            (try PlateCapture.cached(in: folder), try PlateCapture.cached(in: folder, dark: false))
        }.value
    }

    /// Applies an icon the user brought. Returns why it failed, if it did.
    func apply(_ icon: OwnIcon, to item: AppItem) async -> String? {
        guard license.isLicensed else { return nil }
        working = true
        defer { working = false }
        let url = item.url
        do {
            let icns = try await Task.detached(priority: .userInitiated) {
                try icon.icns(appLight: try? AppIconSource.originalLightIcon(of: url))
            }.value
            try await client.apply(app: url, icns: icns, own: icon.own)
        } catch {
            _ = note(error, for: item)
            return "\(error)"
        }
        errors[item.id] = nil
        selected.remove(item.id)
        leftOutApps.bringBack(url)
        refreshDock(for: [item.id])
        await rescan()
        return nil
    }

    /// Checking a left-out app brings it back.
    func setSelected(_ item: AppItem, _ on: Bool) {
        guard on else { selected.remove(item.id); return }
        if item.leftOut {
            leftOutApps.bringBack(item.url)
            if let i = groups[.ready]?.firstIndex(where: { $0.id == item.id }) { groups[.ready]?[i].leftOut = false }
        }
        selected.insert(item.id)
    }

    /// After a report: an applied app is reverted, and the app stays unchecked until its icon changes.
    func leaveOut(_ item: AppItem, from group: AppGroup) async {
        leftOutApps.leaveOut(item.url)
        if group == .applied {
            await revert([item])
        } else if let i = groups[.ready]?.firstIndex(where: { $0.id == item.id }) {
            groups[.ready]?[i].leftOut = true
            selected.remove(item.id)
        }
    }

    /// The three icons a report shows: the light icon, Lampblack's dark icon (for apps it would give
    /// one) and the one macOS draws in Dark.
    func reportIcons(for item: AppItem, in group: AppGroup) async -> BadIconReport.Icons {
        let url = item.url
        let given = item.light
        let folder = Self.cacheFolder
        let makesOne = group == .ready || group == .applied
        return await Task.detached(priority: .userInitiated) { () -> BadIconReport.Icons in
            let light = given ?? (try? AppIconSource.originalLightIcon(of: url))
            var lampblack: CGImage?
            if makesOne, let light, let plate = try? PlateCapture.cached(in: folder) {
                lampblack = (try? DarkGenerator(plate: plate).generate(light: light))?.image(pixels: BadIconReport.pixels)
            }
            return BadIconReport.Icons(light: light.flatMap { try? IcnsBuilder.scaled($0, to: BadIconReport.pixels) },
                                       lampblack: lampblack,
                                       macos: SystemDarkening.darkIcon(of: url, pixels: BadIconReport.pixels))
        }.value
    }

    /// What Share Your Dock draws: every app Lampblack turned dark, and Lampblack's own dark icon.
    func dockShareApps() async -> (apps: [DockShareApp], badge: CGImage?) {
        let records = (try? await client.status()) ?? []
        return await Task.detached(priority: .userInitiated) {
            (DockShare.apps(records, dock: DockRefresher.keptApps), SystemDarkening.darkIcon(of: Bundle.main.bundleURL))
        }.value
    }

    /// Records a failure on the app; returns false when the batch should stop: the helper is
    /// unreachable, or Full Disk Access was turned off (the window goes back to asking for it).
    private func note(_ error: Error, for item: AppItem) -> Bool {
        if case HelperClientError.unreachable = error {
            refreshHelper()
            alert = "\(error)"
            return false
        }
        refreshFullDiskAccess()
        guard fullDiskAccess else { return false }
        errors[item.id] = "\(error)"
        return true
    }

    private func rescan() async {
        // Apps included from Custom Icons and not applied stay where the user put them.
        let included = items(.ready).filter { $0.light != nil && selected.contains($0.id) }
        await scan()
        for item in included where !items(.ready).contains(where: { $0.id == item.id }) {
            groups[.custom]?.removeAll { $0.id == item.id }
            groups[.ready, default: []].append(item)
        }
    }

    // MARK: Background

    /// Called when something changed in the Applications folders. In auto mode, apps installed since
    /// the last scan get a dark icon right away (unless it needs a look), with a notification to undo it.
    func foldersChanged() async {
        let seen = Set(UserDefaults.standard.stringArray(forKey: Keys.seenApps) ?? [])
        await scan()
        guard autoApply, !seen.isEmpty else { return }
        for item in await apply(items(.ready).filter { !seen.contains($0.id) && $0.review == nil && !$0.leftOut }) {
            Notifications.applied(item)
        }
    }

    /// Remembers every app currently installed, so auto mode only acts on apps installed later.
    private func rememberInstalledApps() {
        let all = groups.values.flatMap { $0 }.map(\.id)
        let seen = Set(UserDefaults.standard.stringArray(forKey: Keys.seenApps) ?? [])
        UserDefaults.standard.set(Array(seen.union(all)), forKey: Keys.seenApps)
    }
}
