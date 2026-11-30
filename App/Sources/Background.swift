import AppKit
import LampblackKit
import ServiceManagement
import UserNotifications

/// Lampblack keeps running without a window: a login agent starts it at login with `--background`.
/// It switches icons when the Mac changes between Light and Dark and, in auto mode, watches the
/// Applications folders for new apps.
@MainActor
final class Background {
    static let shared = Background()
    static let argument = "--background"

    private let agent = SMAppService.agent(plistName: "com.wodiom.lampblack.agent.plist")
    private var watcher: FolderWatcher?
    private var iconCheck: Timer?
    private var lastIconsDark: Bool?

    /// Started with `--background` by the login agent, or relaunched by an update that installed
    /// while Lampblack had no window. Read once: the update's flag is cleared on first use.
    static let launchedInBackground: Bool = {
        let afterUpdate = UserDefaults.standard.bool(forKey: Updater.relaunchInBackgroundKey)
        UserDefaults.standard.removeObject(forKey: Updater.relaunchInBackgroundKey)
        return afterUpdate || CommandLine.arguments.contains(argument)
    }()

    func startAtLogin() {
        if agent.status != .enabled { try? agent.register() }
    }

    /// Keeps the helper's icons in step with whether macOS shows dark icons: the icon style in
    /// Appearance settings, which can follow Light/Dark mode. Lampblack reads the new value as soon
    /// as it changes, but the change notification for it never reached Lampblack's process in
    /// testing (it did reach a bare test app), so the value is checked every couple of seconds.
    func watchAppearance() {
        guard iconCheck == nil else { return }
        checkIconStyle()
        let timer = Timer(timeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { Background.shared.checkIconStyle() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        iconCheck = timer
    }

    private func checkIconStyle() {
        let dark = AppModel.iconsAreDark
        guard dark != lastIconsDark else { return }
        lastIconsDark = dark
        Task { await AppModel.shared.appearanceChanged() }
    }

    /// Auto mode: watch for new apps.
    func update(enabled: Bool) {
        if enabled {
            Notifications.requestPermission()
            startWatching()
        } else {
            watcher?.stop()
            watcher = nil
        }
    }

    func startWatching() {
        guard watcher == nil else { return }
        let folders = Scanner.defaultFolders.map(\.path).filter { FileManager.default.fileExists(atPath: $0) }
        // An install writes many files; wait for it to settle before looking.
        watcher = FolderWatcher(paths: folders, latency: 5) {
            Task { @MainActor in await AppModel.shared.foldersChanged() }
        }
    }
}

/// "Dark icon added" notifications with an Undo button.
@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifications()
    private nonisolated static let category = "applied"
    private nonisolated static let undo = "undo"

    static func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let undo = UNNotificationAction(identifier: undo, title: "Undo")
        center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [undo], intentIdentifiers: [])])
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func applied(_ item: AppItem) {
        let content = UNMutableNotificationContent()
        content.title = item.name
        content.body = "Now has a dark icon."
        content.categoryIdentifier = category
        content.userInfo = ["path": item.url.path]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.url.path, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == Self.undo,
              let path = response.notification.request.content.userInfo["path"] as? String else { return }
        await MainActor.run {
            let model = AppModel.shared
            if let item = model.items(.applied).first(where: { $0.id == path }) {
                Task { await model.revert([item]) }
            }
        }
    }
}
