import CoreGraphics
import Foundation

/// An app in the Share Your Dock picture, with its icon before and after Lampblack.
public struct DockShareApp: Identifiable, @unchecked Sendable {
    public let path: String
    public let before: CGImage
    public let after: CGImage
    /// Carries an icon the user brought instead of one Lampblack made.
    public let own: Bool

    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }

    public init(path: String, before: CGImage, after: CGImage, own: Bool) {
        self.path = path
        self.before = before
        self.after = after
        self.own = own
    }
}

public enum DockShare {
    static let iconPixels = 512

    /// The apps Lampblack turned dark: the ones in the Dock first, in its order, then the rest by name.
    /// `dock` holds the paths of the Dock's apps. Icons come from the files the helper keeps, so they
    /// are the applied ones even while macOS shows light icons. An app is left out when either of its
    /// icons can't be read.
    public static func apps(_ records: [HelperRecord], dock: [String], stateFolder: URL = IconService.stateFolder) -> [DockShareApp] {
        let places = Dictionary(dock.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return records
            .filter { $0.state == .applied }
            .compactMap { app($0, stateFolder: stateFolder) }
            .sorted { a, b in
                let first = places[a.path] ?? .max, second = places[b.path] ?? .max
                return first == second ? a.name.localizedStandardCompare(b.name) == .orderedAscending : first < second
            }
    }

    private static func app(_ record: HelperRecord, stateFolder: URL) -> DockShareApp? {
        guard let name = record.icon,
              let file = try? IcnsFile(data: Data(contentsOf: IconService.iconsFolder(in: stateFolder).appendingPathComponent(name))),
              let after = file.darkSet?.largestImage(),
              // The light half may be the user's own icon, or a stand-in, when they brought the icon.
              let before = record.own == nil
                ? file.largestImage()
                : try? AppIconSource.originalLightIcon(of: URL(fileURLWithPath: record.path)),
              let smallBefore = try? IcnsBuilder.scaled(before, to: iconPixels),
              let smallAfter = try? IcnsBuilder.scaled(after, to: iconPixels)
        else { return nil }
        return DockShareApp(path: record.path, before: smallBefore, after: smallAfter, own: record.own != nil)
    }
}
