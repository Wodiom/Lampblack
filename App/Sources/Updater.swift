import AppKit
import Sparkle

/// Self-updating through Sparkle. The feed, the public key and installing in the background are
/// set in Info.plist (project.yml); this decides when a downloaded update may install, and gives
/// Settings and the menu something to call.
///
/// Sparkle asks once, on the second launch, before it checks for anything. After that it checks
/// daily. Debug builds never check: they'd be offered the release build.
@MainActor
final class Updater: NSObject {
    static let shared = Updater()

    /// Set before an update installs while Lampblack runs without a window, so the relaunched copy
    /// goes back to the background instead of opening its window.
    static let relaunchInBackgroundKey = "RelaunchInBackgroundAfterUpdate"

    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    func start() {
        #if !DEBUG
        controller.startUpdater()
        #endif
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Shows Sparkle's own window, including "You're up to date".
    func checkForUpdates() {
        NSApp.activate()
        controller.checkForUpdates(nil)
    }
}

extension Updater: SPUUpdaterDelegate {
    /// Sparkle installs a downloaded update when the app quits, but Lampblack rarely quits: it keeps
    /// running in the background to switch icons. So it installs straight away, unless icons are
    /// being applied or reverted; then it waits for the quit after all.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        guard !AppModel.shared.working else { return false }
        let inBackground = !NSApp.windows.contains { $0.isVisible }
        UserDefaults.standard.set(inBackground, forKey: Self.relaunchInBackgroundKey)
        immediateInstallationBlock()
        return true
    }
}
