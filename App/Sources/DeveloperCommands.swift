import LampblackKit
import Foundation
import ServiceManagement

/// Commands for trying the helper from a terminal, run as the signed app so the helper accepts them:
/// `Lampblack.app/Contents/MacOS/Lampblack <command>`.
enum DeveloperCommands {
    static let usage = """
    usage: Lampblack <command>
      install-helper          register the helper; macOS asks for approval in System Settings › Login Items
      remove-helper           unregister the helper
      helper-status           the helper's registration state
      status                  apps the helper looks after
      apply <App.app>...      generate dark icons and apply them through the helper
      revert <App.app>...     revert apps through the helper
      revert-all              revert every app
      refresh-dock            clear the Dock's icon cache and restart the Dock
    """

    static let names: Set = ["install-helper", "remove-helper", "helper-status", "status", "apply", "revert", "revert-all", "refresh-dock"]

    static var daemon: SMAppService { SMAppService.daemon(plistName: HelperIdentity.plistName) }

    static func run(_ args: [String]) async -> Int32 {
        do {
            switch (args.first, args.count) {
            case ("install-helper", 1):
                do {
                    try daemon.register()
                } catch {
                    // Registering throws while approval is pending; the status below says so.
                    print("register: \(error.localizedDescription)")
                }
                if daemon.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                print(describe(daemon.status))
            case ("remove-helper", 1):
                try await daemon.unregister()
                print(describe(daemon.status))
            case ("helper-status", 1):
                print(describe(daemon.status))
            case ("status", 1):
                for record in try await HelperClient().status() { print("\(record.state.rawValue)  \(record.path)") }
            case ("apply", 2...):
                let generator = DarkGenerator(plate: try PlateCapture.capture())
                let client = HelperClient()
                for path in args.dropFirst() {
                    let app = URL(fileURLWithPath: path)
                    do {
                        let light = try AppIconSource.originalLightIcon(of: app)
                        try await client.apply(app: app, icns: generator.generate(light: light).icns(light: light))
                        print("applied  \(path)")
                    } catch {
                        print("failed   \(path): \(error)")
                    }
                }
            case ("revert", 2...):
                let client = HelperClient()
                for path in args.dropFirst() {
                    do {
                        try await client.revert(app: URL(fileURLWithPath: path))
                        print("reverted \(path)")
                    } catch {
                        print("failed   \(path): \(error)")
                    }
                }
            case ("revert-all", 1):
                for (path, why) in try await HelperClient().revertAll() { print("failed   \(path): \(why)") }
            case ("refresh-dock", 1):
                DockRefresher.refresh()
            default:
                print(usage)
                return 2
            }
            return 0
        } catch {
            print("error: \(error)")
            return 1
        }
    }

    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: "helper: not registered"
        case .enabled: "helper: enabled"
        case .requiresApproval: "helper: waiting for approval in System Settings › General › Login Items"
        case .notFound: "helper: not found in the app bundle"
        @unknown default: "helper: unknown state"
        }
    }
}
