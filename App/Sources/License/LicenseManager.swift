import Foundation

/// The license key the user bought on Polar. Lampblack does nothing without one.
///
/// A key works on up to three Macs: entering it activates this Mac with Polar, and Remove
/// License frees the slot again. Buyers can also free a Mac in Polar's customer portal. The
/// activation is checked again at each launch; once accepted it keeps working without a network
/// for `offlineGrace`, and a key or activation Polar turns down (refunded, revoked, freed) is
/// forgotten.
///
/// https://polar.sh/docs/features/benefits/license-keys
@MainActor
@Observable
final class LicenseManager {
    nonisolated static let offlineGrace: TimeInterval = 30 * 86_400
    nonisolated static let checkoutURL = URL(string: "https://buy.polar.sh/polar_cl_th4kDJJIfZ661RC6SSHvNZRziZE95NQiOhc260Z0vv6")!

    /// The checkout link the Buy button opens, tagged so the order's metadata in Polar says it
    /// came from the app, and from which version.
    nonisolated static var buyURL: URL {
        guard var components = URLComponents(url: checkoutURL, resolvingAgainstBaseURL: false) else { return checkoutURL }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        components.queryItems = [
            URLQueryItem(name: "utm_source", value: "lampblack-app"),
            URLQueryItem(name: "utm_medium", value: "app"),
            URLQueryItem(name: "utm_campaign", value: "welcome"),
            URLQueryItem(name: "utm_term", value: "app-\(version)"),
        ]
        return components.url ?? checkoutURL
    }

    enum VerifyError: Error, Equatable {
        /// Polar has never heard of the key, or of this Mac's activation.
        case unknown
        /// Polar knows the key and turned it down, for this reason.
        case rejected(String)
        /// Polar couldn't be reached, or answered with something other than its own verdict.
        case unreachable
    }

    struct Stored: Codable, Equatable {
        var key: String
        /// This Mac's activation of the key on Polar.
        var activationID: String
        var email: String?
        var verified: Date
    }

    private(set) var stored: Stored?
    private(set) var isChecking = false
    /// Why the last activation or launch check didn't work out.
    var error: String?

    @ObservationIgnored private let file: URL

    init(directory: URL) {
        file = directory.appendingPathComponent("license.json")
        stored = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
    }

    var isLicensed: Bool { stored != nil }

    /// Asks Polar about this Mac's activation again. Without an answer, the license holds until
    /// the grace period runs out.
    func refresh() async {
        guard var current = stored else { return }
        isChecking = true
        defer { isChecking = false }
        do throws(VerifyError) {
            let body = try await Self.post("validate", ["key": current.key, "activation_id": current.activationID])
            current.email = Self.email(in: body) ?? current.email
            current.verified = Date()
            save(current)
        } catch .unreachable {
            if Date().timeIntervalSince(current.verified) > Self.offlineGrace {
                save(nil)
                error = "Lampblack couldn't check your license for a month. Connect to the internet and enter your key again."
            }
        } catch .unknown {
            save(nil)
            error = "This Mac was removed from your license. Enter your key again to add it back."
        } catch {
            save(nil)
            self.error = Self.message(for: error)
        }
    }

    func activate(_ rawKey: String) async {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        error = nil
        isChecking = true
        defer { isChecking = false }
        do throws(VerifyError) {
            let label = Host.current().localizedName ?? "Mac"
            let body = try await Self.post("activate", ["key": key, "label": label])
            guard let id = body["id"] as? String else { throw VerifyError.unreachable }
            save(Stored(key: key, activationID: id, email: Self.email(in: body), verified: Date()))
        } catch {
            self.error = Self.message(for: error)
        }
    }

    /// Frees this Mac's slot on Polar and forgets the key here. Offline, the slot stays taken
    /// until the buyer frees it in Polar's customer portal.
    func remove() async {
        error = nil
        if let current = stored {
            _ = try? await Self.post("deactivate", ["key": current.key, "activation_id": current.activationID])
        }
        save(nil)
    }

    private static func message(for error: VerifyError) -> String {
        switch error {
        case .unknown: "Lampblack doesn't know this key. Check that you copied all of it."
        case .rejected(let reason): reason
        case .unreachable: "Lampblack couldn't check your key. Try again once you're online."
        }
    }

    private func save(_ value: Stored?) {
        stored = value
        guard let value, let data = try? JSONEncoder().encode(value) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: Polar

    nonisolated static let polarOrganizationID = "760e4bf4-f5a2-4a74-8a22-66da54f6f33b"
    /// The license-key benefit of the Lampblack product. The same organization sells other apps.
    nonisolated static let polarBenefitID = "85334c05-dee1-47e2-b542-2f920682d8af"

    /// Calls one of the customer-portal license endpoints, which take no access token, only the
    /// organization. No Polar-Version header: Polar retires a pinned version after about nine
    /// months and then answers 404 to everything.
    private nonisolated static func post(_ endpoint: String, _ fields: [String: String]) async throws(VerifyError) -> [String: Any] {
        let url = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/\(endpoint)")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: fields.merging(["organization_id": polarOrganizationID]) { a, _ in a })
        let data: Data
        let status: Int
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            data = body
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw .unreachable
        }
        return try verdict(data, status: status)
    }

    /// Reads Polar's answer. Polar only says yes to a granted key, so a refunded or revoked one
    /// comes back as a 404, and a key on all its Macs as a 403. Only Polar's own error bodies
    /// count as a no: anything else (an outage, a proxy's page) leaves the license as it was.
    nonisolated static func verdict(_ data: Data, status: Int) throws(VerifyError) -> [String: Any] {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 204 { return [:] }
        if status == 200, let json {
            // Activations nest the key; validation answers with the key itself.
            let key = json["license_key"] as? [String: Any] ?? json
            guard let benefit = key["benefit_id"] as? String else { throw .unreachable }
            guard benefit == polarBenefitID else { throw .rejected("This key is for a different app.") }
            return json
        }
        guard let detail = json?["detail"] as? String else { throw .unreachable }
        switch (status, json?["error"] as? String) {
        case (404, "ResourceNotFound"):
            // "Not found" is Polar's stock answer for a key or activation it doesn't have.
            throw detail == "Not found" ? .unknown : .rejected(detail)
        case (403, "NotPermitted"):
            throw .rejected("Your license is already on 3 Macs. Remove it from one in Lampblack's Settings, then try again.")
        default:
            throw .unreachable
        }
    }

    private nonisolated static func email(in body: [String: Any]) -> String? {
        let key = body["license_key"] as? [String: Any] ?? body
        return (key["customer"] as? [String: Any])?["email"] as? String
    }
}
