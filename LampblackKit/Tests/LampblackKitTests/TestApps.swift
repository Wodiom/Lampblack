import Foundation

/// Throwaway app bundles in a temp folder. Tests never touch installed apps.
struct TestApp {
    let url: URL

    /// A minimal launchable bundle: a real executable and the given icns.
    static func make(iconIcns: Data, in folder: URL, name: String = "Sample") throws -> TestApp {
        let app = folder.appendingPathComponent("\(name).app")
        let contents = app.appendingPathComponent("Contents")
        let fm = FileManager.default
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/\(name)"))
        try iconIcns.write(to: contents.appendingPathComponent("Resources/AppIcon.icns"))
        let plist: [String: Any] = [
            "CFBundleIdentifier": "test.lampblack.\(UUID().uuidString)",
            "CFBundleExecutable": name,
            "CFBundleIconFile": "AppIcon",
            "CFBundlePackageType": "APPL",
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return TestApp(url: app)
    }
}

final class TempFolder {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("lampblack-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}
