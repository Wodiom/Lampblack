import AppKit
import LampblackKit
import ServiceManagement
import UserNotifications

/// Auto mode keeps Lampblack running without a window: a login agent starts it at login with
/// `--background`, and it watches the Applications folders for new apps.
@MainActor
final class Background {
    static let shared = Background()
    static let argument = "--background"

    private let agent = SMAppService.agent(plistName: "com.magicelklabs.lampblack.agent.plist")
    private var watcher: FolderWatcher?

    /// Started with `--background` by the login agent.
    static var launchedInBackground: Bool { CommandLine.arguments.contains(argument) }

    func update(enabled: Bool) {
        if enabled {
            try? agent.register()
            Notifications.requestPermission()
            startWatching()
        } else {
            agent.unregister { _ in }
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
