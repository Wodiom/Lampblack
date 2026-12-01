import AppKit
import LampblackKit

/// A bad-icon report as the Wodiom report relay at report.wodiom.com takes it (source: the
/// Wodiom/report-relay repo; change the payload in both places together). No license key, Mac name or file path goes in it.
struct BadIconReport {
    static let endpoint: URL = {
        #if DEBUG
        // Points a Debug build at `npx wrangler dev` in the report-relay repo.
        if let local = ProcessInfo.processInfo.environment["LAMPBLACK_REPORT_URL"].flatMap(URL.init(string:)) { return local }
        #endif
        return URL(string: "https://report.wodiom.com/")!
    }()
    /// Size of the icons sent along.
    static let pixels = 256

    enum Kind: String, CaseIterable, Identifiable {
        case logo, background, leaveAlone = "leave-alone", macos, other
        var id: Self { self }

        var title: String {
            switch self {
            case .logo: "The logo is lost or the wrong colour"
            case .background: "The background is wrong"
            case .leaveAlone: "It should have been left alone"
            case .macos: "macOS's own dark icon is bad"
            case .other: "Something else"
            }
        }
    }

    struct Icons {
        var light: CGImage?
        var lampblack: CGImage?
        var macos: CGImage?
    }

    var kind: Kind
    var note: String
    var email: String
    let app: URL
    let icons: Icons
    let reviewNote: String?

    private struct Payload: Encodable {
        struct App: Encodable { let name, bundleID, version: String }
        var product = "lampblack"
        let productVersion: String
        let kind: String
        let app: App
        let macos, iconStyle, reviewNote, note, email: String
        let images: [String: String]
    }

    static func isPlausibleEmail(_ email: String) -> Bool {
        email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    private func payload() throws -> Payload {
        let bundle = Bundle(url: app)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var images: [String: String] = [:]
        for (name, image) in [("light", icons.light), ("lampblack", icons.lampblack), ("macos", icons.macos)] {
            if let image { images[name] = try IcnsBuilder.pngData(image).base64EncodedString() }
        }
        return Payload(
            productVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            kind: kind.rawValue,
            app: .init(name: app.deletingPathExtension().lastPathComponent,
                       bundleID: bundle?.bundleIdentifier ?? "unknown",
                       version: bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
            macos: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            iconStyle: UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme") ?? "",
            reviewNote: reviewNote ?? "",
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            email: email.trimmingCharacters(in: .whitespaces),
            images: images)
    }

    enum SendError: LocalizedError {
        case unreachable
        case rejected(String)

        var errorDescription: String? {
            switch self {
            case .unreachable: "Couldn't send the report. Check your connection and try again."
            case let .rejected(message): message
            }
        }
    }

    func send(session: URLSession = .shared) async throws {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload())
        request.timeoutInterval = 30
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SendError.unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw SendError.unreachable }
        if (200..<300).contains(status) { return }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (400..<500).contains(status) || status == 503, let message = json?["error"] as? String {
            throw SendError.rejected(message)
        }
        throw SendError.unreachable
    }
}
