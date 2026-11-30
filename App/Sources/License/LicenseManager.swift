import Foundation

/// The license key the user bought on Polar. Lampblack does nothing without one.
///
/// The key is checked with Polar when it's entered and again at each launch. A key accepted
/// once keeps working without a network for `offlineGrace`; a key Polar turns down (refunded,
/// revoked, unknown) is forgotten. Polar doesn't cap how many Macs use a key.
///
/// https://polar.sh/docs/features/benefits/license-keys
@MainActor
@Observable
final class LicenseManager {
    nonisolated static let offlineGrace: TimeInterval = 30 * 86_400
    nonisolated static let checkoutURL = URL(string: "https://buy.polar.sh/polar_cl_th4kDJJIfZ661RC6SSHvNZRziZE95NQiOhc260Z0vv6")!

    enum VerifyError: Error, Equatable {
        /// Polar has never heard of the key.
        case unknown
        /// Polar knows the key and turned it down, for this reason.
        case rejected(String)
        /// Polar couldn't be reached, or answered with something other than its own verdict.
        case unreachable
    }

    typealias Verifier = @Sendable (_ key: String) async throws(VerifyError) -> String?

    struct Stored: Codable, Equatable {
        var key: String
        var email: String?
        var verified: Date
    }

    private(set) var stored: Stored?
    private(set) var isChecking = false
    /// Why the last activation or launch check didn't work out.
    var error: String?

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let verify: Verifier
    @ObservationIgnored private let now: () -> Date

    init(directory: URL, verify: @escaping Verifier = LicenseManager.polar, now: @escaping () -> Date = Date.init) {
        file = directory.appendingPathComponent("license.json")
        self.verify = verify
        self.now = now
        stored = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
    }

    var isLicensed: Bool { stored != nil }

    /// Asks Polar about the saved key again. Without an answer, the key holds until the grace
    /// period runs out.
    func refresh() async {
        guard var current = stored else { return }
        isChecking = true
        defer { isChecking = false }
        do throws(VerifyError) {
            current.email = try await verify(current.key) ?? current.email
            current.verified = now()
            save(current)
        } catch .unreachable {
            if now().timeIntervalSince(current.verified) > Self.offlineGrace {
                save(nil)
                error = "Lampblack couldn't check your license for a month. Connect to the internet and enter your key again."
            }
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
            let email = try await verify(key)
            save(Stored(key: key, email: email, verified: now()))
        } catch {
            self.error = Self.message(for: error)
        }
    }

    /// Forgets the key on this Mac, to move it to another one.
    func remove() {
        error = nil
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

    private nonisolated static let validateURL =
        URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/validate")!

    /// The customer-portal endpoint, which takes no access token, only the organization.
    /// No Polar-Version header: Polar retires a pinned version after about nine months and
    /// then answers 404 to everything. Returns the buyer's email.
    nonisolated static let polar: Verifier = { (key: String) async throws(VerifyError) -> String? in
        var request = URLRequest(url: validateURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["key": key, "organization_id": polarOrganizationID])
        let data: Data
        let status: Int
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            data = body
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw .unreachable
        }
        return try email(from: data, status: status)
    }

    /// Reads Polar's answer. Polar only says yes to a granted key, so a refunded or revoked one
    /// comes back as a 404. Only Polar's own error bodies count as a no: anything else (an outage,
    /// a proxy's page) leaves the key as it was.
    nonisolated static func email(from data: Data, status: Int) throws(VerifyError) -> String? {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200 {
            guard let benefit = json?["benefit_id"] as? String else { throw .unreachable }
            guard benefit == polarBenefitID else { throw .rejected("This key is for a different app.") }
            return (json?["customer"] as? [String: Any])?["email"] as? String
        }
        guard status == 404, json?["error"] as? String == "ResourceNotFound",
              let detail = json?["detail"] as? String
        else { throw .unreachable }
        // "Not found" is Polar's stock answer for a key it doesn't have.
        throw detail == "Not found" ? .unknown : .rejected(detail)
    }
}
