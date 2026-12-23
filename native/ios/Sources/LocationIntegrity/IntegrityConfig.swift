import Foundation

/// Tuning for ``LocationIntegrity`` and ``LocationAnalyzer``. The defaults
/// suit attendance and field-sales apps and match the other platforms.
public struct IntegrityConfig: Sendable {
    /// Travel faster than this between two samples is impossible speed.
    public var maxSpeedKmh: Double = 300
    /// Impossible speed needs at least this much movement, in meters.
    public var minImpossibleTravelMeters: Double = 250
    /// Samples less accurate than this are flagged as low accuracy.
    public var maxAcceptableAccuracyMeters: Double = 100
    /// Samples claiming accuracy at or below this are suspicious.
    public var minPlausibleAccuracyMeters: Double = 1
    /// This many identical coordinates in a row are flagged; 0 disables.
    public var repeatedCoordinateCount: Int = 5
    /// Samples older than this are stale, in milliseconds.
    public var maxSampleAgeMillis: Int64 = 120_000
    /// How many previous samples the analyzer keeps.
    public var historySize: Int = 20
    /// Up to this much GPS error is forgiven when checking a geofence.
    public var maxGeofenceToleranceMeters: Double = 25
    /// Scores at or above this are medium risk.
    public var mediumRiskThreshold: Int = 30
    /// Scores at or above this are high risk.
    public var highRiskThreshold: Int = 60
    /// Overrides for ``IntegritySignal/defaultWeight``.
    public var weights: [IntegritySignal: Int] = [:]
    /// How long a device check result is reused, in milliseconds.
    public var deviceCheckCacheMillis: Int64 = 300_000
    /// A fix this far in the future, or a clock this far off, is tampering.
    public var maxClockSkewMillis: Int64 = 120_000
    /// Speed mismatch is only checked above this computed speed.
    public var speedMismatchMinKmh: Double = 30
    /// Speed mismatch when the measured speed is below this fraction.
    public var speedMismatchRatio: Double = 0.25
    /// Consecutive moving samples examined for synthetic movement; 0 disables.
    public var syntheticWindow: Int = 6
    /// Largest speed variation (std dev / mean) still treated as synthetic.
    public var syntheticMaxSpeedVariation: Double = 0.01
    /// Largest heading change, in degrees, still treated as synthetic.
    public var syntheticMaxBearingDeviation: Double = 0.5

    public init() {}

    /// The weight used for `signal`.
    public func weight(of signal: IntegritySignal) -> Int { weights[signal] ?? signal.defaultWeight }

    /// The risk level for a score.
    public func level(for score: Int) -> RiskLevel {
        if score >= highRiskThreshold { return .high }
        if score >= mediumRiskThreshold { return .medium }
        return .low
    }
}
