import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var settings: NSWindow?
    private let model = AppModel.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        Task { await model.license.refresh() }
        Updater.shared.start()
        Notifications.setUp()
        if model.autoApply { Background.shared.startWatching() }
        if model.helper == .ready { Background.shared.startAtLogin() }
        Background.shared.watchAppearance()
        if Background.launchedInBackground {
            NSApp.setActivationPolicy(.accessory)
            Task { await model.foldersChanged() }
        } else {
            showMainWindow()
        }
    }

    /// Opening Lampblack while it runs in the background brings up its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMainWindow() }
        return true
    }

    /// Full Disk Access may have been turned off in System Settings while Lampblack was away.
    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshFullDiskAccess()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Lampblack keeps switching icons with the appearance without a window or a Dock icon.
        guard model.helper == .ready else { return true }
        NSApp.setActivationPolicy(.accessory)
        return false
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Lampblack"
            window.minSize = NSSize(width: 640, height: 420)
            let content = NSHostingController(rootView: RootView().environment(model))
            // The window keeps its own size instead of shrinking to the views' ideal size.
            content.sizingOptions = []
            window.contentViewController = content
            window.setContentSize(NSSize(width: 880, height: 560))
            window.center()
            window.setFrameAutosaveName("MainWindow")
            window.isReleasedWhenClosed = false
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func showSettings(_ sender: Any?) {
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 220),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Settings"
            let content = NSHostingController(rootView: SettingsView().environment(model))
            content.sizingOptions = .preferredContentSize
            window.contentViewController = content
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func checkForUpdates(_ sender: Any?) {
        Updater.shared.checkForUpdates()
    }

    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "About Lampblack", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Lampblack", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Lampblack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "Lampblack", action: nil, keyEquivalent: "").submenu = app

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = window
        NSApp.windowsMenu = window
        return main
    }
}
