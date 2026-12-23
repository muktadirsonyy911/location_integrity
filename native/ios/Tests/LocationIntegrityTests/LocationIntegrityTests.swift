import CryptoKit
import Foundation
import XCTest

@testable import LocationIntegrity

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("../..").standardizedFileURL

/// The server package's App Attest test fixture: a development key whose
/// attestation chains to a test root the server tests trust.
private let fixture: [String: Any] = {
    let url = repoRoot.appendingPathComponent("packages/location_integrity_server/test/fixtures/app_attest.json")
    return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
}()

private func fx(_ path: String) -> String {
    var value: Any = fixture
    for key in path.split(separator: ".") { value = (value as! [String: Any])[String(key)]! }
    return value as! String
}

/// Acts like DCAppAttestService, using the fixture's key, so the bodies it
/// produces verify on the server.
private final class FixtureAppAttest: AppAttestProvider, @unchecked Sendable {
    var supported = true
    var counter: UInt32 = 0
    var failAssertionWith: AttestationError?
    var attestedChallenges: [Data] = []
    private let lock = NSLock()

    var isSupported: Bool { supported }

    func generateKey() async throws -> String { fx("development.keyId") }

    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        lock.withLock { attestedChallenges.append(clientDataHash) }
        return Data(base64Encoded: fx("development.attestation"))!
    }

    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        if let failAssertionWith { throw failAssertionWith }
        let count = lock.withLock { () -> UInt32 in
            counter += 1
            return counter
        }
        let rpIdHash = Data(SHA256.hash(data: Data("\(fx("teamId")).\(fx("bundleId"))".utf8)))
        var authData = rpIdHash
        authData.append(0x40)
        withUnsafeBytes(of: count.bigEndian) { authData.append(contentsOf: $0) }
        let nonce = Data(SHA256.hash(data: authData + clientDataHash))
        let key = try P256.Signing.PrivateKey(pemRepresentation: fx("developmentPrivateKeyPem"))
        let signature = try key.signature(for: nonce).derRepresentation
        return cbor(["signature": signature, "authenticatorData": authData])
    }

    private func cbor(_ map: [(String, Data)]) -> Data {
        func head(_ major: UInt8, _ n: Int) -> [UInt8] {
            n < 24 ? [major << 5 | UInt8(n)] : n < 256 ? [major << 5 | 24, UInt8(n)] : [major << 5 | 25, UInt8(n >> 8), UInt8(n & 0xff)]
        }
        var out = Data(head(5, map.count))
        for (k, v) in map {
            out.append(contentsOf: head(3, k.utf8.count))
            out.append(contentsOf: Array(k.utf8))
            out.append(contentsOf: head(2, v.count))
            out.append(v)
        }
        return out
    }

    private func cbor(_ dict: KeyValuePairs<String, Data>) -> Data { cbor(dict.map { ($0.key, $0.value) }) }
}

private final class MemoryKeyIdStore: KeyIdStore, @unchecked Sendable {
    private var value: String?
    private let lock = NSLock()
    func load() -> String? { lock.withLock { value } }
    func save(_ keyId: String?) { lock.withLock { value = keyId } }
}

/// Hands out challenges in order and records registrations.
private actor FakeServer {
    private var challenges: [String]
    private(set) var registrations: [DeviceRegistration] = []
    var refuseRegistration = false

    init(challenges: [String]) { self.challenges = challenges }

    func challenge() throws -> String {
        guard !challenges.isEmpty else { throw URLError(.badServerResponse) }
        return challenges.removeFirst()
    }

    func register(_ r: DeviceRegistration) throws {
        if refuseRegistration { throw URLError(.userAuthenticationRequired) }
        registrations.append(r)
    }

    func setRefuse(_ refuse: Bool) { refuseRegistration = refuse }
}

private let now: Int64 = 1_767_258_000_000  // 2026-01-01T09:00:00Z
private let dhaka = LocationSample(latitude: 23.8103, longitude: 90.4125, timestampMillis: now, accuracy: 8)
private let cleanDevice = DeviceIntegrity()

final class LocationIntegrityTests: XCTestCase {
    private func make(
        attestation: AttestationOptions? = nil,
        provider: FixtureAppAttest = FixtureAppAttest(),
        store: KeyIdStore = MemoryKeyIdStore(),
        device: DeviceIntegrity = cleanDevice,
        clock: @escaping @Sendable () -> Int64 = { now }
    ) -> LocationIntegrity {
        LocationIntegrity(
            config: IntegrityConfig(), attestation: attestation, deviceCheck: { device },
            attestor: ReportAttestor(provider: provider, store: store), clock: clock)
    }

    private func options(_ server: FakeServer) -> AttestationOptions {
        AttestationOptions(
            getChallenge: { try await server.challenge() },
            registerDevice: { try await server.register($0) })
    }

    func testCleanSampleIsTrusted() async {
        let report = await make().verify(dhaka)
        XCTAssertTrue(report.isTrusted)
        XCTAssertEqual(report.riskScore, 0)
        XCTAssertEqual(report.checkedAtMillis, now)
        XCTAssertEqual(report.summary, "Low risk (0/100): no problems found")
    }

    func testMockedSampleIsHighRisk() async {
        var mocked = dhaka
        mocked.isMocked = true
        let report = await make(device: DeviceIntegrity(isRooted: true, details: ["/var/jb"])).verify(mocked)
        XCTAssertEqual(report.riskLevel, .high)
        XCTAssertEqual(report.riskScore, 90)
        XCTAssertTrue(report.has(.mockLocation))
        XCTAssertEqual(report.reasons.last, "Device is rooted or jailbroken (/var/jb)")
    }

    func testGeofenceUsesAccuracyAsTolerance() async {
        let office = CircularGeofence(center: GeoCoordinate(latitude: 23.8103, longitude: 90.4125), radiusMeters: 50)
        let edge = LocationSample(latitude: 23.8103 + 55 / 111_195.0, longitude: 90.4125, timestampMillis: now, accuracy: 8)
        let report = await make().verify(edge, geofence: office)
        XCTAssertEqual(report.insideGeofence, true)
        XCTAssertTrue(report.isTrusted, "Being outside is a business rule, not a risk signal")
    }

    func testTrustedTimeDetectsClockSetBack() async {
        let integrity = make()
        await integrity.syncTrustedTime(millis: now + 3_600_000)
        let offset = await integrity.clockOffsetMillis
        XCTAssertEqual(offset, 3_600_000)
        let report = await integrity.verify(dhaka)
        XCTAssertEqual(report.findings.map(\.message), ["Device clock is 60.0 min behind trusted server time"])
        XCTAssertEqual(report.checkedAtMillis, now + 3_600_000)
    }

    func testDeviceResultIsCachedUntilForced() async {
        let calls = Counter()
        let integrity = LocationIntegrity(
            config: IntegrityConfig(), attestation: nil,
            deviceCheck: { await calls.increment(); return cleanDevice }, attestor: nil, clock: { now })
        _ = await integrity.checkDevice()
        _ = await integrity.verify(dhaka)
        var count = await calls.value
        XCTAssertEqual(count, 1)
        _ = await integrity.checkDevice(forceRefresh: true)
        await integrity.reset()
        _ = await integrity.checkDevice()
        count = await calls.value
        XCTAssertEqual(count, 3)
        let skipped = await integrity.verify(dhaka, includeDeviceChecks: false)
        XCTAssertNil(skipped.device)
    }

    func testRealDeviceChecker() async {
        let device = await DeviceChecker().check()
        XCTAssertTrue(device.available)
        XCTAssertFalse(device.isRooted, "\(device.details)")
        XCTAssertFalse(device.isHooked, "\(device.details)")
        #if targetEnvironment(simulator)
            XCTAssertTrue(device.isEmulator)
        #else
            XCTAssertFalse(device.isEmulator)
        #endif
    }

    func testUnattestedCheckInBody() async throws {
        let checkIn = try await make().checkIn(dhaka)
        XCTAssertFalse(checkIn.isAttested)
        let json = checkIn.jsonObject()
        XCTAssertEqual(json["platform"] as? String, "none")
        XCTAssertEqual(json["reason"] as? String, "notConfigured")
    }

    func testRegistersOnceThenSignsPayload() async throws {
        let server = FakeServer(challenges: ["registration-challenge-1", "n1", "n2"])
        let provider = FixtureAppAttest()
        let integrity = make(attestation: options(server), provider: provider)

        let first = try await integrity.checkIn(dhaka)
        let second = try await integrity.checkIn(dhaka)
        let registrations = await server.registrations
        XCTAssertEqual(registrations.count, 1)
        XCTAssertEqual(registrations[0].jsonObject()["challenge"] as? String, "registration-challenge-1")
        XCTAssertEqual(provider.attestedChallenges, [Data(SHA256.hash(data: Data("registration-challenge-1".utf8)))])

        let signed = try XCTUnwrap(first.attestation)
        XCTAssertTrue(second.isAttested)
        let payload = try JSONSerialization.jsonObject(with: Data(signed.payload.utf8)) as! [String: Any]
        XCTAssertEqual(payload["nonce"] as? String, "n1")
        XCTAssertEqual((payload["report"] as? [String: Any])?["riskScore"] as? Int, 0)
        XCTAssertEqual(signed.requestHash, ReportAttestor.base64Url(Data(SHA256.hash(data: Data(signed.payload.utf8)))))
        XCTAssertFalse(signed.requestHash.contains("="))
        XCTAssertEqual(first.jsonObject()["keyId"] as? String, fx("development.keyId"))
    }

    func testRefusedRegistrationThrowsAndRetriesWithNewKey() async throws {
        let server = FakeServer(challenges: ["c1", "c2", "n1"])
        await server.setRefuse(true)
        let store = MemoryKeyIdStore()
        let integrity = make(attestation: options(server), store: store)
        do {
            _ = try await integrity.checkIn(dhaka)
            XCTFail("Expected the server error")
        } catch is URLError {}
        XCTAssertNil(store.load(), "A refused key is forgotten")
        await server.setRefuse(false)
        let checkIn = try await integrity.checkIn(dhaka)
        XCTAssertTrue(checkIn.isAttested)
    }

    func testUnsupportedDeviceSendsReportUnattested() async throws {
        let provider = FixtureAppAttest()
        provider.supported = false
        let integrity = make(attestation: options(FakeServer(challenges: ["n1"])), provider: provider)
        let checkIn = try await integrity.checkIn(dhaka)
        XCTAssertEqual(checkIn.attestationError?.code, .unsupported)
        XCTAssertEqual(checkIn.jsonObject()["reason"] as? String, "unsupported")
    }

    func testLostKeyIsForgotten() async throws {
        let provider = FixtureAppAttest()
        let store = MemoryKeyIdStore()
        store.save("old-key")
        provider.failAssertionWith = AttestationError(.notRegistered, "invalid key", platformCode: 2)
        let integrity = make(attestation: options(FakeServer(challenges: ["n1"])), provider: provider, store: store)
        let checkIn = try await integrity.checkIn(dhaka)
        XCTAssertEqual(checkIn.attestationError?.code, .notRegistered)
        XCTAssertNil(store.load())
    }

    func testReportJsonMatchesSchema() async throws {
        let report = await make().verify(dhaka)
        let json = try JSONSerialization.jsonObject(with: report.jsonData()) as! [String: Any]
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        XCTAssertEqual(json["checkedAt"] as? String, "2026-01-01T09:00:00.000Z")
        let sample = json["sample"] as! [String: Any]
        XCTAssertEqual(sample["timestamp"] as? String, "2026-01-01T09:00:00.000Z")
        XCTAssertEqual(sample["lat"] as? Double, 23.8103)
        XCTAssertNil(sample["isMocked"])
        XCTAssertEqual((json["device"] as! [String: Any])["available"] as? Bool, true)
    }

    /// Writes spec/native/ios-check-ins.json, which the server package's
    /// native_fixtures_test.dart verifies. Set UPDATE_FIXTURES=true to rewrite;
    /// otherwise the bodies are only checked for shape.
    func testServerFixtures() async throws {
        let server = FakeServer(challenges: ["registration-challenge-1", "ios-nonce-1", "ios-nonce-2"])
        let integrity = make(attestation: options(server))
        let attested = try await integrity.checkIn(dhaka)
        var mocked = LocationSample(
            latitude: 23.8104, longitude: 90.4126, timestampMillis: now, accuracy: 8, isMocked: true)
        mocked.speed = nil
        let highRisk = try await integrity.checkIn(mocked)
        let unattested = try await make().checkIn(dhaka)
        let registration = await server.registrations.first!

        let bodies: [String: Any] = [
            "registration": registration.jsonObject(),
            "attested": attested.jsonObject(),
            "attestedHighRisk": highRisk.jsonObject(),
            "unattested": unattested.jsonObject(),
        ]
        XCTAssertEqual(attested.jsonObject()["platform"] as? String, "appAttest")
        XCTAssertEqual(highRisk.report.riskLevel, .high)

        let url = repoRoot.appendingPathComponent("spec/native/ios-check-ins.json")
        if ProcessInfo.processInfo.environment["UPDATE_FIXTURES"] == "true" || !FileManager.default.fileExists(atPath: url.path) {
            let data = try JSONSerialization.data(withJSONObject: bodies, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url)
        }
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
