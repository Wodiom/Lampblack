import LampblackKit
import Foundation

// Lampblack's privileged helper: a launchd daemon running as root, so it can set icons on apps
// that belong to the system (App Store and installer apps). It only writes custom icons, only on
// apps in the Applications folders, and only for the signed Lampblack app.

let folders = IconService.systemFolders.filter { FileManager.default.fileExists(atPath: $0.path) }
let service: IconService
do {
    service = try IconService(stateFolder: URL(fileURLWithPath: "/Library/Application Support/Lampblack"), allowedFolders: folders)
} catch {
    FileHandle.standardError.write(Data("lampblack-helper: can't open its state: \(error)\n".utf8))
    exit(1)
}

// Apps may have updated while the helper wasn't running.
service.reconcile()
let watcher = FolderWatcher(paths: folders.map(\.path)) { service.reconcile() }

let delegate = HelperListener(service: service, callerRequirement: HelperIdentity.appRequirement)
let listener = NSXPCListener(machServiceName: HelperIdentity.helperID)
listener.delegate = delegate
listener.resume()

withExtendedLifetime((watcher, delegate, listener)) { dispatchMain() }
