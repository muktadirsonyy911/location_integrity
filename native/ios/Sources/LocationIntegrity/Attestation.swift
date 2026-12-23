import CryptoKit
import Foundation

#if canImport(DeviceCheck)
    import DeviceCheck
#endif

/// Why attestation failed.
public struct AttestationError: Error, Sendable, CustomStringConvertible {
    public enum Code: String, Sendable {
        /// No App Attest on this device (simulator, Mac, older hardware).
        case unsupported
        /// No App Attest key yet: register the device first.
        case notRegistered
        /// A temporary problem; retry later.
        case transient
        /// The service refused or failed.
        case failed
    }

    public let code: Code
    public let message: String
    /// The `DCError.Code` raw value, when available.
    public let platformCode: Int?

    public init(_ code: Code, _ message: String, platformCode: Int? = nil) {
        self.code = code
        self.message = message
        self.platformCode = platformCode
    }

    public var description: String {
        "AttestationError(\(code.rawValue): \(message)\(platformCode.map { ", platformCode: \($0)" } ?? ""))"
    }
}

/// A one-time App Attest key registration. Send ``jsonObject()`` to your
/// server, which verifies it against the challenge and stores the key.
public struct DeviceRegistration: Sendable {
    /// The App Attest key identifier (base64).
    public let keyId: String
    /// Apple's attestation object, base64.
    public let attestation: String
    /// The server challenge it is bound to.
    public let challenge: String

    public func jsonObject() -> [String: Any] {
        ["platform": "appAttest", "keyId": keyId, "attestation": attestation, "challenge": challenge]
    }
}

/// A report bound to a server nonce and signed with the App Attest key.
/// Send ``jsonObject()`` to your server.
public struct AttestedReport: Sendable {
    public let report: IntegrityReport
    /// The exact JSON text that was signed: `{"nonce": ..., "report": ...}`.
    public let payload: String
    /// base64url SHA-256 of ``payload``, without padding.
    public let requestHash: String
    /// The App Attest assertion, base64.
    public let token: String
    /// The App Attest key that signed it.
    public let keyId: String

    /// The body your server expects, as the other platforms send it.
    public func jsonObject() -> [String: Any] {
        ["platform": "appAttest", "payload": payload, "requestHash": requestHash, "token": token, "keyId": keyId]
    }
}

/// The App Attest operations, replaceable in tests.
public protocol AppAttestProvider: Sendable {
    var isSupported: Bool { get }
    func generateKey() async throws -> String
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data
}

/// Where the App Attest key id is kept. The id is not secret.
public protocol KeyIdStore: Sendable {
    func load() -> String?
    func save(_ keyId: String?)
}

/// Keeps the key id in `UserDefaults`, under the same key as the Flutter
/// plugin, so an app moving between them keeps its registration.
public struct UserDefaultsKeyIdStore: KeyIdStore {
    public static let key = "dev.muktadir.location_integrity.appAttestKeyId"
    public init() {}
    public func load() -> String? { UserDefaults.standard.string(forKey: Self.key) }
    public func save(_ keyId: String?) { UserDefaults.standard.set(keyId, forKey: Self.key) }
}

#if canImport(DeviceCheck)
    /// The real App Attest service.
    @available(iOS 14.0, macOS 11.0, *)
    public struct SystemAppAttestProvider: AppAttestProvider {
        public init() {}

        private var service: DCAppAttestService { .shared }

        public var isSupported: Bool { service.isSupported }

        public func generateKey() async throws -> String {
            do { return try await service.generateKey() } catch { throw Self.map(error) }
        }

        public func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
            do { return try await service.attestKey(keyId, clientDataHash: clientDataHash) } catch {
                throw Self.map(error)
            }
        }

        public func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
            do { return try await service.generateAssertion(keyId, clientDataHash: clientDataHash) } catch {
                throw Self.map(error)
            }
        }

        static func map(_ error: Error) -> AttestationError {
            let dc = error as? DCError
            let code: AttestationError.Code
            switch dc?.code {
            case .featureUnsupported?: code = .unsupported
            case .serverUnavailable?: code = .transient
            case .invalidKey?: code = .notRegistered
            default: code = .failed
            }
            return AttestationError(code, error.localizedDescription, platformCode: dc?.code.rawValue)
        }
    }
#endif

/// Binds reports to App Attest assertions. Register the device once with
/// ``registerDevice(challenge:)``, then call ``attest(_:nonce:)`` per check-in.
public actor ReportAttestor {
    private let provider: AppAttestProvider
    private let store: KeyIdStore

    public init(provider: AppAttestProvider, store: KeyIdStore = UserDefaultsKeyIdStore()) {
        self.provider = provider
        self.store = store
    }

    #if canImport(DeviceCheck)
        /// Uses the system App Attest service.
        @available(iOS 14.0, macOS 11.0, *)
        public init() {
            self.init(provider: SystemAppAttestProvider())
        }
    #endif

    /// Whether App Attest works on this device.
    public var isSupported: Bool { provider.isSupported }

    /// Whether ``registerDevice(challenge:)`` must be called before ``attest(_:nonce:)``.
    public func needsRegistration() -> Bool { provider.isSupported && store.load() == nil }

    /// Creates and attests a new key bound to the server's one-time `challenge`.
    public func registerDevice(challenge: String) async throws -> DeviceRegistration {
        guard provider.isSupported else {
            throw AttestationError(.unsupported, "App Attest is not supported on this device")
        }
        let keyId = try await provider.generateKey()
        let hash = Data(SHA256.hash(data: Data(challenge.utf8)))
        let attestation = try await provider.attestKey(keyId, clientDataHash: hash)
        store.save(keyId)
        return DeviceRegistration(keyId: keyId, attestation: attestation.base64EncodedString(), challenge: challenge)
    }

    /// Signs `report` together with the server's single-use `nonce`.
    public func attest(_ report: IntegrityReport, nonce: String) async throws -> AttestedReport {
        precondition(!nonce.isEmpty, "nonce must not be empty")
        guard provider.isSupported else {
            throw AttestationError(.unsupported, "App Attest is not supported on this device")
        }
        guard let keyId = store.load() else {
            throw AttestationError(.notRegistered, "No App Attest key. Register the device first.")
        }
        let payload = try Self.payload(report, nonce: nonce)
        let digest = Data(SHA256.hash(data: Data(payload.utf8)))
        do {
            let assertion = try await provider.generateAssertion(keyId, clientDataHash: digest)
            return AttestedReport(
                report: report, payload: payload, requestHash: Self.base64Url(digest),
                token: assertion.base64EncodedString(), keyId: keyId)
        } catch let error as AttestationError where error.code == .notRegistered {
            store.save(nil)  // The key is gone, for example after a restore.
            throw error
        }
    }

    /// Forgets the key, for example after the server refused the registration.
    public func reset() { store.save(nil) }

    /// The exact text that is hashed and signed.
    static func payload(_ report: IntegrityReport, nonce: String) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: ["nonce": nonce, "report": report.jsonObject()], options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static func base64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
