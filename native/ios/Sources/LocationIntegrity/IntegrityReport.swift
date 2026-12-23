import Foundation

/// The result of verifying one location sample.
public struct IntegrityReport: Sendable, CustomStringConvertible {
    /// Version of the JSON format.
    public static let schemaVersion = 1

    /// Everything suspicious that was found.
    public let findings: [IntegrityFinding]
    /// Sum of finding weights, clamped to 0–100.
    public let riskScore: Int
    /// ``riskScore`` mapped to a level using the configured thresholds.
    public let riskLevel: RiskLevel
    /// Whether the sample was inside the geofence, or `nil` when none was
    /// given. Being outside is a business rule, so it does not affect the score.
    public let insideGeofence: Bool?
    /// Device check results, or `nil` when they were skipped.
    public let device: DeviceIntegrity?
    /// The sample that was verified.
    public let sample: LocationSample?
    /// When the check ran, in milliseconds since 1970, by trusted time if synced.
    public let checkedAtMillis: Int64?

    public init(
        findings: [IntegrityFinding],
        config: IntegrityConfig = IntegrityConfig(),
        insideGeofence: Bool? = nil,
        device: DeviceIntegrity? = nil,
        sample: LocationSample? = nil,
        checkedAtMillis: Int64? = nil
    ) {
        let score = min(100, max(0, findings.reduce(0) { $0 + $1.weight }))
        self.findings = findings
        self.riskScore = score
        self.riskLevel = config.level(for: score)
        self.insideGeofence = insideGeofence
        self.device = device
        self.sample = sample
        self.checkedAtMillis = checkedAtMillis
    }

    /// `true` when ``riskLevel`` is low.
    public var isTrusted: Bool { riskLevel == .low }

    /// Whether a finding for `signal` is present.
    public func has(_ signal: IntegritySignal) -> Bool { findings.contains { $0.signal == signal } }

    /// The reasons behind the score, most serious first.
    public var reasons: [String] {
        findings.enumerated()
            .sorted { $0.element.weight != $1.element.weight ? $0.element.weight > $1.element.weight : $0.offset < $1.offset }
            .map(\.element.message)
    }

    /// One line for logs or a supervisor screen.
    public var summary: String {
        let level: String
        switch riskLevel {
        case .low: level = "Low risk"
        case .medium: level = "Medium risk"
        case .high: level = "High risk"
        }
        let why = reasons
        return why.isEmpty
            ? "\(level) (\(riskScore)/100): no problems found"
            : "\(level) (\(riskScore)/100): \(why.joined(separator: "; "))"
    }

    /// JSON form, the same schema as the other platforms, for audit logs and
    /// `location_integrity_server`.
    public func jsonObject() -> [String: Any] {
        var json: [String: Any] = [
            "schemaVersion": Self.schemaVersion,
            "riskScore": riskScore,
            "riskLevel": riskLevel.rawValue,
            "trusted": isTrusted,
            "findings": findings.map { $0.jsonObject() },
        ]
        if let insideGeofence { json["insideGeofence"] = insideGeofence }
        if let checkedAtMillis { json["checkedAt"] = ISO8601.format(millis: checkedAtMillis) }
        if let sample { json["sample"] = sample.jsonObject() }
        if let device { json["device"] = device.jsonObject() }
        return json
    }

    /// ``jsonObject()`` encoded as UTF-8 JSON.
    public func jsonData() throws -> Data {
        try JSONSerialization.data(withJSONObject: jsonObject(), options: [.sortedKeys])
    }

    public var description: String {
        "IntegrityReport(score: \(riskScore), level: \(riskLevel.rawValue), "
            + "insideGeofence: \(insideGeofence.map(String.init) ?? "nil"), findings: \(findings))"
    }
}

/// Results of the device checks.
public struct DeviceIntegrity: Hashable, Sendable {
    /// Jailbroken (iOS) or rooted (Android).
    public var isRooted = false
    /// Running on a simulator or emulator.
    public var isEmulator = false
    /// Developer options enabled (Android only; always `false` on iOS).
    public var isDeveloperMode = false
    /// A debugger is attached.
    public var isDebuggerAttached = false
    /// A hooking framework such as Frida or Substrate was detected.
    public var isHooked = false
    /// Installed fake-GPS apps (Android only; iOS apps cannot see other apps).
    public var spoofingApps: [String] = []
    /// Fake-GPS apps selected as the mock location app (Android only).
    public var activeMockApps: [String] = []
    /// Automatic date and time is off (Android only).
    public var isAutoTimeDisabled = false
    /// Explanations of what was found.
    public var details: [String] = []
    /// `false` when the checks could not run.
    public var available = true

    public init(
        isRooted: Bool = false, isEmulator: Bool = false, isDeveloperMode: Bool = false,
        isDebuggerAttached: Bool = false, isHooked: Bool = false, spoofingApps: [String] = [],
        activeMockApps: [String] = [], isAutoTimeDisabled: Bool = false, details: [String] = [],
        available: Bool = true
    ) {
        self.isRooted = isRooted
        self.isEmulator = isEmulator
        self.isDeveloperMode = isDeveloperMode
        self.isDebuggerAttached = isDebuggerAttached
        self.isHooked = isHooked
        self.spoofingApps = spoofingApps
        self.activeMockApps = activeMockApps
        self.isAutoTimeDisabled = isAutoTimeDisabled
        self.details = details
        self.available = available
    }

    /// Result used when the checks cannot run.
    public static let unavailable = DeviceIntegrity(available: false)

    /// Converts the flags into weighted findings, in a fixed order.
    public func findings(config: IntegrityConfig) -> [IntegrityFinding] {
        guard available else { return [] }
        let detailText = details.isEmpty ? "" : " (\(details.joined(separator: "; ")))"
        func f(_ signal: IntegritySignal, _ message: String) -> IntegrityFinding {
            IntegrityFinding(signal: signal, message: message, weight: config.weight(of: signal))
        }
        var result: [IntegrityFinding] = []
        if isRooted { result.append(f(.rootedDevice, "Device is rooted or jailbroken\(detailText)")) }
        if isEmulator { result.append(f(.emulator, "Running on an emulator or simulator")) }
        if isHooked { result.append(f(.hookingFramework, "Hooking framework detected\(detailText)")) }
        if !activeMockApps.isEmpty {
            result.append(f(.mockAppActive, "Selected as mock location app: \(activeMockApps.joined(separator: ", "))"))
        }
        if !spoofingApps.isEmpty {
            result.append(f(.spoofingAppInstalled, "Fake GPS apps installed: \(spoofingApps.joined(separator: ", "))"))
        }
        if isDebuggerAttached { result.append(f(.debuggerAttached, "A debugger is attached")) }
        if isDeveloperMode { result.append(f(.developerMode, "Developer options are enabled")) }
        if isAutoTimeDisabled { result.append(f(.autoTimeDisabled, "Automatic date and time is turned off")) }
        return result
    }

    /// JSON form, the same as the other platforms'.
    public func jsonObject() -> [String: Any] {
        [
            "available": available, "isRooted": isRooted, "isEmulator": isEmulator,
            "isDeveloperMode": isDeveloperMode, "isDebuggerAttached": isDebuggerAttached,
            "isHooked": isHooked, "isAutoTimeDisabled": isAutoTimeDisabled,
            "spoofingApps": spoofingApps, "activeMockApps": activeMockApps, "details": details,
        ]
    }
}
