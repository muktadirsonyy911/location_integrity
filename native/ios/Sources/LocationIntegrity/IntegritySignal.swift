import Foundation

/// Something suspicious found while verifying a location.
public enum IntegritySignal: String, CaseIterable, Sendable {
    /// The platform reported the fix as simulated.
    case mockLocation
    /// The distance from the previous sample needs an impossible speed.
    case impossibleSpeed
    /// The sample's timestamp is earlier than the previous sample's.
    case timeTravel
    /// The device clock disagrees with the fix or with trusted server time.
    case clockTampering
    /// The position moved fast but the measured speed stayed near zero.
    case speedMismatch
    /// Near-constant speed in a near-perfect straight line (joystick apps).
    case syntheticMovement
    /// The sample is older than the configured maximum age.
    case staleSample
    /// The exact same coordinates repeated many times; real GPS jitters.
    case repeatedCoordinates
    /// Accuracy is implausibly precise for consumer GPS.
    case suspiciousAccuracy
    /// Accuracy is too poor to trust the position.
    case lowAccuracy
    /// The device is jailbroken.
    case rootedDevice
    /// The app is running on a simulator.
    case emulator
    /// A hooking framework such as Frida or Substrate was detected.
    case hookingFramework
    /// A known fake-GPS app is installed (Android only).
    case spoofingAppInstalled
    /// A fake-GPS app is selected as the mock location app (Android only).
    case mockAppActive
    /// Automatic date and time is turned off (Android only).
    case autoTimeDisabled
    /// A debugger is attached to the app.
    case debuggerAttached
    /// Developer options are enabled (Android only).
    case developerMode

    /// How much this signal adds to the risk score unless overridden.
    public var defaultWeight: Int {
        switch self {
        case .mockLocation: return 60
        case .impossibleSpeed: return 50
        case .timeTravel: return 40
        case .clockTampering: return 40
        case .speedMismatch: return 35
        case .syntheticMovement: return 25
        case .staleSample: return 15
        case .repeatedCoordinates: return 25
        case .suspiciousAccuracy: return 20
        case .lowAccuracy: return 10
        case .rootedDevice: return 30
        case .emulator: return 40
        case .hookingFramework: return 50
        case .spoofingAppInstalled: return 30
        case .mockAppActive: return 55
        case .autoTimeDisabled: return 10
        case .debuggerAttached: return 20
        case .developerMode: return 5
        }
    }
}

/// Overall assessment of a report's risk score.
public enum RiskLevel: String, Sendable {
    case low, medium, high
}

/// One suspicious finding with a human-readable explanation.
public struct IntegrityFinding: Hashable, Sendable, CustomStringConvertible {
    public let signal: IntegritySignal
    public let message: String
    public let weight: Int

    public init(signal: IntegritySignal, message: String, weight: Int) {
        self.signal = signal
        self.message = message
        self.weight = weight
    }

    /// JSON form: signal name, weight and message.
    public func jsonObject() -> [String: Any] {
        ["signal": signal.rawValue, "weight": weight, "message": message]
    }

    public var description: String { "\(signal.rawValue) (+\(weight)): \(message)" }
}
