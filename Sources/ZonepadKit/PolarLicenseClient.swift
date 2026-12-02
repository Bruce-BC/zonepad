import Foundation
import ZonepadCore

public enum ValidationResult: Equatable, Sendable {
    case valid(expiresAt: Date?)
    /// The provider says explicitly that the key is revoked or disabled (refund, cancel, disable): the only answer
    /// that ends a lifetime key (§18.3 · §18.9).
    case revoked
    /// HTTP 404: the key or activation was not found. Not an explicit revoke (§18.9 §6: a deleted organization, a moved
    /// path or a closed provider answer the same), so no key kind acts on it — subscription / test keys run out
    /// through their expiry and grace.
    case notFound
}

public enum LicenseError: Error, Equatable, Sendable {
    case limitReached
    case invalidKey
    case network
    /// No organization id in `ZonepadLicenseConfig` (before launch): activation is off, the trial still runs.
    case notConfigured
}

/// A payment provider's public license endpoints (§18.3). Never holds a seller secret (§18.5).
public protocol LicenseProvider: Sendable {
    func activate(key: String, label: String, deviceID: String) async throws -> LicenseRecord
    func validate(_ r: LicenseRecord) async throws -> ValidationResult
    func deactivate(_ r: LicenseRecord) async throws
}

/// One JSON POST; injected so tests make no network calls.
public protocol HTTPTransport: Sendable {
    func post(_ url: URL, json: Data) async throws -> (status: Int, body: Data)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}
    public func post(_ url: URL, json: Data) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = json
        let config = URLSessionConfiguration.ephemeral  // no cookies or cache of key traffic on disk
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// Public constants only (§18.5): Polar organization and benefit ids are not secrets.
public enum ZonepadLicenseConfig {
    // filled at launch (docs/ops/polar-setup.md §3–4)
    public static let organizationID = ""
    // filled at launch (docs/ops/polar-setup.md §3–4)
    public static let perpetualBenefitID = ""
    // filled at launch (docs/ops/polar-setup.md §3–4)
    public static let subscriptionBenefitID = ""
    // filled at launch (docs/ops/polar-setup.md §3–4)
    public static let testBenefitID = ""
    /// Customer portal: buyers free Macs, see keys and receipts there (§18.10). Empty = 「기기 관리…」 disabled.
    // filled at launch (docs/ops/polar-setup.md §3–4)
    public static let portalURLString = ""
    public static var portalURL: URL? { portalURLString.isEmpty ? nil : URL(string: portalURLString) }

    public static let productionBaseURL = URL(string: "https://api.polar.sh/v1")!
    public static let sandboxBaseURL = URL(string: "https://sandbox-api.polar.sh/v1")!

    /// The app's provider: nil until the organization id is filled in.
    public static func provider(transport: HTTPTransport = URLSessionTransport()) -> LicenseProvider? {
        PolarSettings.from(organizationID: organizationID, baseURL: productionBaseURL, perpetual: perpetualBenefitID,
                           subscription: subscriptionBenefitID, test: testBenefitID)
            .map { PolarLicenseClient(settings: $0, transport: transport) }
    }
}

public struct PolarSettings: Equatable, Sendable {
    public var organizationID: String
    public var baseURL: URL
    /// benefit id → key kind (docs/ops/polar-setup.md §4: one benefit per kind).
    public var benefits: [String: LicenseKind]

    public init(organizationID: String, baseURL: URL, benefits: [String: LicenseKind]) {
        self.organizationID = organizationID; self.baseURL = baseURL; self.benefits = benefits
    }

    /// nil when `organizationID` is empty (provider disabled); empty benefit ids are left out.
    public static func from(organizationID: String, baseURL: URL, perpetual: String, subscription: String,
                            test: String) -> PolarSettings? {
        guard !organizationID.isEmpty else { return nil }
        var b: [String: LicenseKind] = [:]
        if !perpetual.isEmpty { b[perpetual] = .lifetime }
        if !subscription.isEmpty { b[subscription] = .subscription }
        if !test.isEmpty { b[test] = .test }
        return PolarSettings(organizationID: organizationID, baseURL: baseURL, benefits: b)
    }
}

/// Polar's public customer-portal license endpoints (no access token): `POST /v1/customer-portal/license-keys/
/// activate | validate | deactivate` with `key` and `organization_id` (docs/ops/polar-setup.md §1).
public struct PolarLicenseClient: LicenseProvider {
    public static let providerName = "polar"
    public let settings: PolarSettings
    let transport: HTTPTransport

    public init(settings: PolarSettings, transport: HTTPTransport = URLSessionTransport()) {
        self.settings = settings; self.transport = transport
    }

    // unconfirmed until Polar sandbox (docs/ops/polar-setup.md §7 T1)
    struct KeyData: Decodable {
        var benefit_id: String?
        var status: String?
        var expires_at: String?
    }

    // unconfirmed until Polar sandbox (docs/ops/polar-setup.md §7 T1)
    struct Activation: Decodable {
        var id: String
        var license_key: KeyData?
    }

    public func activate(key: String, label: String, deviceID: String) async throws -> LicenseRecord {
        let (status, body) = try await post("activate", ["key": key, "organization_id": settings.organizationID, "label": label])
        guard (200..<300).contains(status) else { throw Self.activationError(status: status, body: body) }
        guard let a = try? JSONDecoder().decode(Activation.self, from: body), let data = a.license_key,
              let benefit = data.benefit_id, let kind = settings.benefits[benefit], Self.isGranted(data.status)
        else { throw LicenseError.invalidKey }
        return LicenseRecord(key: key, activationID: a.id, kind: kind, expiresAt: Self.date(data.expires_at),
                             provider: Self.providerName, deviceID: deviceID)
    }

    public func validate(_ r: LicenseRecord) async throws -> ValidationResult {
        let (status, body) = try await post("validate", ["key": r.key, "organization_id": settings.organizationID,
                                                         "activation_id": r.activationID])
        if status == 404 { return .notFound }  // no conclusion (§18.9 §6): only an explicit status revokes
        guard (200..<300).contains(status) else { throw LicenseError.network }  // anything else: no conclusion
        guard let data = try? JSONDecoder().decode(KeyData.self, from: body) else { throw LicenseError.network }
        if let s = data.status, s == "revoked" || s == "disabled" { return .revoked }
        return .valid(expiresAt: Self.date(data.expires_at))
    }

    public func deactivate(_ r: LicenseRecord) async throws {
        let (status, _) = try await post("deactivate", ["key": r.key, "organization_id": settings.organizationID,
                                                        "activation_id": r.activationID])
        if (200..<300).contains(status) || status == 404 { return }  // 404: already freed (e.g. in the portal)
        throw LicenseError.network
    }

    private func post(_ action: String, _ fields: [String: String]) async throws -> (status: Int, body: Data) {
        let url = settings.baseURL.appendingPathComponent("customer-portal/license-keys/\(action)")
        let json = try JSONSerialization.data(withJSONObject: fields)
        let reply: (status: Int, body: Data)
        do { reply = try await transport.post(url, json: json) } catch { throw LicenseError.network }
        if reply.status >= 500 || reply.status == 0 || reply.status == 429 { throw LicenseError.network }
        return reply
    }

    static func activationError(status: Int, body: Data) -> LicenseError {
        let text = String(data: body, encoding: .utf8)?.lowercased() ?? ""
        if status == 403 || text.contains("limit") { return .limitReached }
        return .invalidKey
    }

    static func isGranted(_ status: String?) -> Bool { status == nil || status == "granted" }

    /// ISO 8601 with or without fractional seconds; nil for null / unparseable.
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }
}
