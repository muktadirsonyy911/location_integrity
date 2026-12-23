import Foundation

/// How ``LocationIntegrity/checkIn(_:geofence:)`` attests reports with App Attest.
public struct AttestationOptions: Sendable {
    /// Fetches a fresh single-use challenge from your server, for example `GET /challenge`.
    public var getChallenge: @Sendable () async throws -> String
    /// Sends a one-time key registration to your server, for example
    /// `POST /register`. Called before the first attested check-in. Throw if
    /// your server refused it.
    public var registerDevice: @Sendable (DeviceRegistration) async throws -> Void

    public init(
        getChallenge: @escaping @Sendable () async throws -> String,
        registerDevice: @escaping @Sendable (DeviceRegistration) async throws -> Void
    ) {
        self.getChallenge = getChallenge
        self.registerDevice = registerDevice
    }
}

/// The result of ``LocationIntegrity/checkIn(_:geofence:)``. Send ``jsonData()`` to your server.
public struct CheckIn: Sendable, CustomStringConvertible {
    /// The integrity report.
    public let report: IntegrityReport
    /// The attestation, or `nil` when the report could not be attested.
    public let attestation: AttestedReport?
    /// Why it is not attested, or `nil`.
    public let attestationError: AttestationError?

    /// Whether the report carries an App Attest assertion.
    public var isAttested: Bool { attestation != nil }

    /// The body to send to your server, the same as the other platforms':
    /// the attested form, or `{"platform": "none", "reason": ..., "report": ...}`.
    public func jsonObject() -> [String: Any] {
        attestation?.jsonObject() ?? [
            "platform": "none",
            "reason": attestationError?.code.rawValue ?? "notConfigured",
            "report": report.jsonObject(),
        ]
    }

    /// ``jsonObject()`` encoded as UTF-8 JSON.
    public func jsonData() throws -> Data {
        try JSONSerialization.data(withJSONObject: jsonObject(), options: [.sortedKeys])
    }

    public var description: String { "CheckIn(attested: \(isAttested), \(report.summary))" }
}

/// Detects fake GPS and tampered check-ins. Keep one instance per signed-in user.
///
/// ```swift
/// let integrity = LocationIntegrity()
/// let report = await integrity.verify(LocationSample(location: location))
/// if !report.isTrusted { print(report.summary) }
/// ```
public actor LocationIntegrity {
    /// The configuration in use.
    public nonisolated let config: IntegrityConfig
    private let attestation: AttestationOptions?
    private let deviceCheck: @Sendable () async -> DeviceIntegrity
    private let attestor: ReportAttestor?
    private let clock: @Sendable () -> Int64

    private let analyzer: LocationAnalyzer
    private var cachedDevice: DeviceIntegrity?
    private var cachedAt: Int64 = 0
    private var trustedOffsetMillis: Int64?

    /// - Parameters:
    ///   - config: Detection thresholds and weights.
    ///   - attestation: Set to attest check-ins with App Attest.
    public init(config: IntegrityConfig = IntegrityConfig(), attestation: AttestationOptions? = nil) {
        #if canImport(DeviceCheck)
            let attestor: ReportAttestor? = attestation == nil ? nil : ReportAttestor()
        #else
            let attestor: ReportAttestor? = nil
        #endif
        self.init(
            config: config, attestation: attestation,
            deviceCheck: { await DeviceChecker().check() },
            attestor: attestor,
            clock: { Int64((Date().timeIntervalSince1970 * 1000).rounded()) })
    }

    /// For tests: replace the device checks, the attestor and the clock.
    init(
        config: IntegrityConfig,
        attestation: AttestationOptions?,
        deviceCheck: @escaping @Sendable () async -> DeviceIntegrity,
        attestor: ReportAttestor?,
        clock: @escaping @Sendable () -> Int64
    ) {
        self.config = config
        self.attestation = attestation
        self.deviceCheck = deviceCheck
        self.attestor = attestor
        self.clock = clock
        self.analyzer = LocationAnalyzer(config: config)
    }

    /// Records trusted time, normally from your server's response (for
    /// example its `Date` header), so later checks detect a device clock
    /// changed by hand.
    public func syncTrustedTime(_ trustedNow: Date) {
        syncTrustedTime(millis: Int64((trustedNow.timeIntervalSince1970 * 1000).rounded()))
    }

    /// ``syncTrustedTime(_:)`` in milliseconds since 1970.
    public func syncTrustedTime(millis trustedNowMillis: Int64) {
        trustedOffsetMillis = trustedNowMillis - clock()
    }

    /// How far the device clock is behind trusted time, or `nil` before ``syncTrustedTime(_:)``.
    public var clockOffsetMillis: Int64? { trustedOffsetMillis }

    /// Runs the device checks, reusing a recent result unless `forceRefresh`.
    public func checkDevice(forceRefresh: Bool = false) async -> DeviceIntegrity {
        let now = clock()
        if !forceRefresh, let cachedDevice, now - cachedAt < config.deviceCheckCacheMillis {
            return cachedDevice
        }
        let result = await deviceCheck()
        cachedDevice = result
        cachedAt = now
        return result
    }

    /// Verifies `sample`; pass a `geofence` to also check it is inside.
    public func verify(
        _ sample: LocationSample, geofence: Geofence? = nil, includeDeviceChecks: Bool = true
    ) async -> IntegrityReport {
        let deviceNow = clock()
        let offset = trustedOffsetMillis
        var findings = analyzer.analyze(sample, nowMillis: deviceNow)

        if let offset, abs(offset) > config.maxClockSkewMillis,
            !findings.contains(where: { $0.signal == .clockTampering })
        {
            let minutes = fixed(Double(abs(offset / 1000)) / 60, 1)
            findings.append(
                IntegrityFinding(
                    signal: .clockTampering,
                    message: "Device clock is \(minutes) min \(offset < 0 ? "ahead of" : "behind") trusted server time",
                    weight: config.weight(of: .clockTampering)))
        }

        var device: DeviceIntegrity?
        if includeDeviceChecks {
            let checked = await checkDevice()
            findings += checked.findings(config: config)
            device = checked
        }

        let inside = geofence?.contains(
            sample.coordinate, toleranceMeters: min(sample.accuracy ?? 0, config.maxGeofenceToleranceMeters))

        return IntegrityReport(
            findings: findings, config: config, insideGeofence: inside, device: device, sample: sample,
            checkedAtMillis: deviceNow + (offset ?? 0))
    }

    /// Verifies `sample` and, when ``AttestationOptions`` were given, signs the
    /// report with App Attest, registering the device first if needed. If
    /// attestation is not possible the report is still returned, unattested,
    /// with the reason.
    ///
    /// - Throws: Only what your `getChallenge` or `registerDevice` throws.
    public func checkIn(_ sample: LocationSample, geofence: Geofence? = nil) async throws -> CheckIn {
        let report = await verify(sample, geofence: geofence)
        guard let attestation, let attestor else {
            return CheckIn(report: report, attestation: nil, attestationError: nil)
        }
        do {
            if await attestor.needsRegistration() {
                let registration = try await attestor.registerDevice(challenge: attestation.getChallenge())
                do {
                    try await attestation.registerDevice(registration)
                } catch {
                    await attestor.reset()  // Try a fresh key next time.
                    throw error
                }
            }
            let signed = try await attestor.attest(report, nonce: attestation.getChallenge())
            return CheckIn(report: report, attestation: signed, attestationError: nil)
        } catch let error as AttestationError {
            return CheckIn(report: report, attestation: nil, attestationError: error)
        }
    }

    /// Clears the movement history and cached device result. Keeps the trusted time offset.
    public func reset() {
        analyzer.reset()
        cachedDevice = nil
    }
}
