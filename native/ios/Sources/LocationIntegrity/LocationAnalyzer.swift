import Foundation

/// Analyzes a stream of location samples. Keeps a short history to compare
/// each sample with the previous ones; use one analyzer per user session and
/// call ``reset()`` on sign-out. Not thread-safe: use it from one thread, or
/// use ``LocationIntegrity``, which is an actor.
public final class LocationAnalyzer {
    public let config: IntegrityConfig
    private var history: [LocationSample] = []

    public init(config: IntegrityConfig = IntegrityConfig()) {
        self.config = config
    }

    /// Samples accepted so far, oldest first.
    public var samples: [LocationSample] { history }

    /// Analyzes `sample` against the history and records it. `nowMillis` is
    /// the device clock, by default the current time.
    public func analyze(_ sample: LocationSample, nowMillis: Int64? = nil) -> [IntegrityFinding] {
        let now = nowMillis ?? Int64((Date().timeIntervalSince1970 * 1000).rounded())
        var findings: [IntegrityFinding] = []
        func add(_ signal: IntegritySignal, _ message: String) {
            findings.append(IntegrityFinding(signal: signal, message: message, weight: config.weight(of: signal)))
        }

        if sample.isMocked == true {
            add(.mockLocation, "The platform flagged this fix as a mock location")
        }

        if let accuracy = sample.accuracy {
            if accuracy <= config.minPlausibleAccuracyMeters {
                add(.suspiciousAccuracy, "Accuracy of \(fixed(accuracy, 1)) m is implausibly precise for consumer GPS")
            } else if accuracy > config.maxAcceptableAccuracyMeters {
                add(
                    .lowAccuracy,
                    "Accuracy of \(fixed(accuracy, 0)) m exceeds the \(fixed(config.maxAcceptableAccuracyMeters, 0)) m limit")
            }
        }

        let age = now - sample.timestampMillis
        if age > config.maxSampleAgeMillis {
            add(.staleSample, "Fix is \(age / 1000) s old")
        } else if -age > config.maxClockSkewMillis {
            // GNSS fixes carry satellite time. A fix "from the future" means
            // the device clock is behind, typically set back by hand.
            add(
                .clockTampering,
                "Fix is timestamped \(-age / 1000) s ahead of the device clock; the clock may have been set back")
        }

        var acceptIntoHistory = true
        if let previous = history.last {
            let elapsed = sample.timestampMillis - previous.timestampMillis
            if elapsed < 0 {
                acceptIntoHistory = false
                add(.timeTravel, "Fix is \(-elapsed / 1000) s older than the previous fix")
            } else if elapsed > 0 {
                let moved = effectiveMeters(previous, sample)
                let speedKmh = moved / Double(elapsed) * 3600
                if speedKmh > config.maxSpeedKmh && moved >= config.minImpossibleTravelMeters {
                    add(
                        .impossibleSpeed,
                        "Moved at \(fixed(speedKmh, 0)) km/h since the previous fix (limit \(fixed(config.maxSpeedKmh, 0)) km/h)")
                }
                checkSpeedMismatch(previous, sample, speedKmh, add)
            }
        }

        if config.repeatedCoordinateCount > 0 {
            var identical = 1
            for h in history.reversed() {
                if h.latitude != sample.latitude || h.longitude != sample.longitude { break }
                identical += 1
            }
            if identical >= config.repeatedCoordinateCount {
                add(.repeatedCoordinates, "Exact same coordinates reported \(identical) times in a row")
            }
        }

        if acceptIntoHistory {
            history.append(sample)
            if history.count > config.historySize {
                history.removeFirst(history.count - config.historySize)
            }
            checkSyntheticMovement(add)
        }
        return findings
    }

    /// Clears the history, for example on sign-out.
    public func reset() { history.removeAll() }

    private func checkSpeedMismatch(
        _ previous: LocationSample, _ sample: LocationSample, _ computedKmh: Double,
        _ add: (IntegritySignal, String) -> Void
    ) {
        guard let before = previous.speed, let after = sample.speed else { return }
        if computedKmh < config.speedMismatchMinKmh { return }
        let measuredKmh = max(before, after) * 3.6
        if measuredKmh < computedKmh * config.speedMismatchRatio {
            add(
                .speedMismatch,
                "Position moved at \(fixed(computedKmh, 0)) km/h but the measured speed was only \(fixed(measuredKmh, 1)) km/h")
        }
    }

    private func checkSyntheticMovement(_ add: (IntegritySignal, String) -> Void) {
        let window = config.syntheticWindow
        if window < 4 || history.count < window { return }
        let points = Array(history.suffix(window))

        var speeds: [Double] = []
        var bearings: [Double] = []
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            let ms = b.timestampMillis - a.timestampMillis
            if ms <= 0 { return }
            let speed = GeoMath.haversineMeters(a.coordinate, b.coordinate) / Double(ms) * 1000
            // Only judge real movement; standing still is covered elsewhere.
            if speed < Self.minMovingSpeedMs { return }
            speeds.append(speed)
            bearings.append(GeoMath.bearingDegrees(a.coordinate, b.coordinate))
        }

        let mean = speeds.reduce(0, +) / Double(speeds.count)
        let variance = speeds.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(speeds.count)
        let variation = variance.squareRoot() / mean

        var maxTurn = 0.0
        for i in 1..<bearings.count {
            let turn = GeoMath.positiveRemainder(bearings[i] - bearings[i - 1] + 540, 360) - 180
            maxTurn = max(maxTurn, abs(turn))
        }

        if variation <= config.syntheticMaxSpeedVariation && maxTurn <= config.syntheticMaxBearingDeviation {
            add(
                .syntheticMovement,
                "Last \(speeds.count) segments moved at a constant \(fixed(mean * 3.6, 1)) km/h "
                    + "(±\(fixed(variation * 100, 2))%) in a straight line (max turn \(fixed(maxTurn, 2))°)")
        }
    }

    /// About 7 km/h: slower segments are dominated by GPS noise.
    private static let minMovingSpeedMs = 2.0

    /// Distance between two samples minus both accuracy radii.
    private func effectiveMeters(_ a: LocationSample, _ b: LocationSample) -> Double {
        let distance = GeoMath.haversineMeters(a.coordinate, b.coordinate)
        let uncertainty = (a.accuracy ?? 0) + (b.accuracy ?? 0)
        return max(0, distance - uncertainty)
    }
}
