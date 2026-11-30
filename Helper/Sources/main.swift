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

// An update replaces the whole app, this binary included, but launchd keeps the old one running.
// So the helper quits once its file has been replaced, between changes, and KeepAlive starts the
// new one.
func fileNumber(_ path: String) -> ino_t? {
    var info = stat()
    return stat(path, &info) == 0 ? info.st_ino : nil
}
let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
let launchedFile = fileNumber(executable)
// Top-level code is main-actor isolated, so the handler has to run on the main queue.
let updateCheck = DispatchSource.makeTimerSource(queue: .main)
updateCheck.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(10))
updateCheck.setEventHandler {
    // Missing for a moment while the app is swapped; the next check catches the new file.
    guard let current = fileNumber(executable), current != launchedFile else { return }
    service.whenIdle { exit(0) }
}
updateCheck.resume()

withExtendedLifetime((watcher, delegate, listener, updateCheck)) { dispatchMain() }
