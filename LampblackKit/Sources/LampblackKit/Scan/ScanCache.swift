import Foundation

/// What the slow part of a scan found for each app: reading its asset catalog and generating a dark
/// icon. Kept on disk, so a scan redoes that only for apps whose icon file changed.
public struct ScanCache: Sendable {
    /// Bump when the generator or the classification changes, so older results aren't reused.
    static let version = 10

    let file: URL

    public init(file: URL) { self.file = file }

    struct Entry: Codable {
        enum Kind: String, Codable {
            case nativeDark, alreadyFine, needsDark, failed
        }

        /// `AppIconSource.stamp` of the app when this was found.
        let stamp: String
        let kind: Kind
        /// The failure, or why the dark icon needs a look.
        let note: String?
        /// The dark icon at `Scanner.previewPixels`, as PNG.
        let preview: Data?
    }

    private struct Contents: Codable {
        let key: String
        let apps: [String: Entry]
    }

    /// Generated icons sit on the system's plate, so they're only reused while the plate is the same.
    private static var key: String { "\(version)|\(PlateCapture.systemKey)" }

    /// Entries by app path.
    func load() -> [String: Entry] {
        guard let data = try? Data(contentsOf: file),
              let contents = try? PropertyListDecoder().decode(Contents.self, from: data),
              contents.key == Self.key
        else { return [:] }
        return contents.apps
    }

    func save(_ apps: [String: Entry]) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(Contents(key: Self.key, apps: apps)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
