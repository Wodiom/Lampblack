import Foundation

public enum ScanError: Error, Equatable {
    case catalogUnreadable(String)
}

/// An app's compiled asset catalog (`Assets.car`), read with the `assetutil` tool macOS ships.
enum AssetCatalog {
    static let assetutil = URL(fileURLWithPath: "/usr/bin/assetutil")

    struct Rendition: Decodable {
        let name: String?
        let appearance: String?

        enum CodingKeys: String, CodingKey {
            case name = "Name"
            case appearance = "Appearance"
        }
    }

    static func url(in bundle: Bundle) -> URL? {
        guard let car = bundle.resourceURL?.appendingPathComponent("Assets.car"),
              FileManager.default.fileExists(atPath: car.path)
        else { return nil }
        return car
    }

    /// The asset name of the app icon: `CFBundleIconName` on the Mac, under `CFBundleIcons` on iOS.
    static func iconName(of bundle: Bundle) -> String? {
        if let name = bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String { return name }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = bundle.object(forInfoDictionaryKey: key) as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let name = primary["CFBundleIconName"] as? String {
                return name
            }
        }
        return nil
    }

    static func renditions(_ car: URL) throws -> [Rendition] {
        let process = Process()
        process.executableURL = assetutil
        process.arguments = ["--info", car.path]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw ScanError.catalogUnreadable(car.path) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // The first element is the catalog header; it decodes as a rendition with no name.
        guard process.terminationStatus == 0, let renditions = try? JSONDecoder().decode([Rendition].self, from: data) else {
            throw ScanError.catalogUnreadable(car.path)
        }
        return renditions
    }
}

/// Whether an app already ships its own dark icon.
public enum NativeDarkDetector {
    /// Appearances under which an icon rendition is the dark one (Mac and iOS catalogs).
    static let darkAppearances: Set<String> = ["NSAppearanceNameDarkAqua", "UIAppearanceDark"]

    /// macOS uses the catalog icon when the app has one, and the `CFBundleIconFile` icns otherwise,
    /// so only that source decides.
    public static func hasDarkIcon(_ app: URL) throws -> Bool {
        guard let bundle = Bundle(url: AppIconSource.wrappedBundle(of: app) ?? app) else { return false }
        if let car = AssetCatalog.url(in: bundle), let name = AssetCatalog.iconName(of: bundle) {
            let icon = try AssetCatalog.renditions(car).filter { $0.name == name }
            if !icon.isEmpty { return icon.contains { $0.appearance.map(darkAppearances.contains) ?? false } }
        }
        guard let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = bundle.url(forResource: (file as NSString).deletingPathExtension, withExtension: "icns"),
              let icns = try? IcnsFile(data: Data(contentsOf: url))
        else { return false }
        return icns.darkSet != nil
    }
}
