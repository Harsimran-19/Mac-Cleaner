import AppKit
import Foundation
import Observation

/// The one-time Pro unlock.
///
/// Licenses are sold and checked by Polar (polar.sh), which handles payment and sales tax as the merchant of record.
/// A key is activated once per Mac (up to the limit set in Polar) and checked again about once a week.
/// When no store is configured in Config/App.xcconfig, the build is a test build and every Pro feature is on.
@MainActor
@Observable
final class ProStore {
    enum State: Equatable {
        case free
        case pro(email: String?)
        /// No store configured: a development or test build.
        case testBuild
    }

    private(set) var state: State
    private(set) var isWorking = false
    var errorMessage: String?

    let checkoutURL: URL?
    let price: String
    private let client: PolarLicenseClient?
    private let defaults: UserDefaults

    private enum Keys {
        static let licenseKey = "proLicenseKey"
        static let activationID = "proActivationID"
        static let email = "proEmail"
        static let lastValidated = "proLastValidated"
    }

    var isUnlocked: Bool { state != .free }
    var isTestBuild: Bool { state == .testBuild }

    var maskedKey: String? {
        guard let key = defaults.string(forKey: Keys.licenseKey), key.count > 8 else { return nil }
        return String(key.prefix(4)) + "…" + String(key.suffix(4))
    }

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let organization = (bundle.object(forInfoDictionaryKey: "MCLicenseOrganizationID") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        let checkout = (bundle.object(forInfoDictionaryKey: "MCCheckoutURL") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        checkoutURL = URL(string: checkout).flatMap { $0.scheme == "https" ? $0 : nil }
        price = (bundle.object(forInfoDictionaryKey: "MCProPrice") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "$19"

        if organization.isEmpty {
            client = nil
            state = .testBuild
        } else {
            client = PolarLicenseClient(organizationID: organization)
            state = defaults.string(forKey: Keys.activationID) != nil
                ? .pro(email: defaults.string(forKey: Keys.email))
                : .free
        }
    }

    func openCheckout() {
        guard let checkoutURL else { return }
        NSWorkspace.shared.open(checkoutURL)
    }

    /// Activates a license key on this Mac.
    func activate(key rawKey: String) async {
        guard let client else { return }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let activation = try await client.activate(key: key, label: Host.current().localizedName ?? "Mac")
            defaults.set(key, forKey: Keys.licenseKey)
            defaults.set(activation.id, forKey: Keys.activationID)
            defaults.set(activation.email, forKey: Keys.email)
            defaults.set(Date(), forKey: Keys.lastValidated)
            state = .pro(email: activation.email)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Frees this Mac's activation, so the key can be used on another Mac.
    func deactivate() async {
        guard let client, let key = defaults.string(forKey: Keys.licenseKey) else { return }
        isWorking = true
        defer { isWorking = false }
        if let activationID = defaults.string(forKey: Keys.activationID) {
            try? await client.deactivate(key: key, activationID: activationID)
        }
        forget()
    }

    /// Checks the license again about once a week. Being offline never locks Pro;
    /// only a key the store reports as revoked or refunded does.
    func revalidateIfNeeded() async {
        guard let client,
              let key = defaults.string(forKey: Keys.licenseKey),
              let activationID = defaults.string(forKey: Keys.activationID) else { return }
        let last = defaults.object(forKey: Keys.lastValidated) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 7 * 24 * 60 * 60 else { return }
        do {
            if try await client.validate(key: key, activationID: activationID) {
                defaults.set(Date(), forKey: Keys.lastValidated)
            } else {
                forget()
                errorMessage = "Your Pro license is no longer active. If you think this is a mistake, contact support with your receipt."
            }
        } catch {
            // Offline or the server is busy: try again later.
        }
    }

    private func forget() {
        for key in [Keys.licenseKey, Keys.activationID, Keys.email, Keys.lastValidated] {
            defaults.removeObject(forKey: key)
        }
        state = .free
    }
}

/// Polar's public license key API, meant to be called from desktop apps. No secret is needed.
struct PolarLicenseClient: Sendable {
    struct Activation: Sendable {
        let id: String
        let email: String?
    }

    enum LicenseError: LocalizedError {
        case notFound
        case refused
        case invalidKey
        case server(Int)
        case unreadable

        var errorDescription: String? {
            switch self {
            case .notFound: return "That license key wasn't found. Check it against the email you got after buying."
            case .refused: return "This key can't be activated here. It may already be in use on its maximum number of Macs, or it was refunded."
            case .invalidKey: return "That doesn't look like a license key."
            case .server(let code): return "The license server had a problem (error \(code)). Please try again in a few minutes."
            case .unreadable: return "The license server sent an answer Mac Cleaner couldn't read. Please try again."
            }
        }
    }

    let organizationID: String
    var baseURL = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys")!

    func activate(key: String, label: String) async throws -> Activation {
        let json = try await post("activate", ["key": key, "organization_id": organizationID, "label": label])
        guard let id = json["id"] as? String else { throw LicenseError.unreadable }
        let licenseKey = json["license_key"] as? [String: Any]
        let customer = licenseKey?["customer"] as? [String: Any]
        return Activation(id: id, email: customer?["email"] as? String)
    }

    /// True when the key is still granted.
    func validate(key: String, activationID: String) async throws -> Bool {
        do {
            let json = try await post("validate", ["key": key, "organization_id": organizationID, "activation_id": activationID])
            return (json["status"] as? String) == "granted"
        } catch LicenseError.notFound {
            return false
        } catch LicenseError.refused {
            return false
        }
    }

    func deactivate(key: String, activationID: String) async throws {
        _ = try await post("deactivate", ["key": key, "organization_id": organizationID, "activation_id": activationID])
    }

    private func post(_ action: String, _ body: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: baseURL.appendingPathComponent(action))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            if data.isEmpty { return [:] }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LicenseError.unreadable }
            return json
        case 404: throw LicenseError.notFound
        case 403: throw LicenseError.refused
        case 422: throw LicenseError.invalidKey
        default: throw LicenseError.server(status)
        }
    }
}
