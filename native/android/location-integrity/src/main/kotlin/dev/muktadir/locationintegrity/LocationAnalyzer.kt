package dev.muktadir.locationintegrity

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Analyzes a stream of location samples. Keeps a short history to compare
 * each sample with the previous ones; use one analyzer per user session and
 * call [reset] on sign-out. Not thread-safe: call it from one thread, or
 * use [LocationIntegrity], which synchronizes.
 */
public class LocationAnalyzer @JvmOverloads constructor(
    public val config: IntegrityConfig = IntegrityConfig(),
) {
    private val history = ArrayList<LocationSample>()

    /** Samples accepted so far, oldest first. */
    public val samples: List<LocationSample> get() = history.toList()

    /**
     * Analyzes [sample] against the history and records it. [nowMillis] is the
     * device clock, by default [System.currentTimeMillis].
     */
    @JvmOverloads
    public fun analyze(sample: LocationSample, nowMillis: Long = System.currentTimeMillis()): List<IntegrityFinding> {
        val findings = ArrayList<IntegrityFinding>()
        fun add(signal: IntegritySignal, message: String) {
            findings += IntegrityFinding(signal, message, config.weightOf(signal))
        }

        if (sample.isMocked == true) {
            add(IntegritySignal.mockLocation, "The platform flagged this fix as a mock location")
        }

        val accuracy = sample.accuracy
        if (accuracy != null) {
            if (accuracy <= config.minPlausibleAccuracyMeters) {
                add(
                    IntegritySignal.suspiciousAccuracy,
                    "Accuracy of ${accuracy.fixed(1)} m is implausibly precise for consumer GPS",
                )
            } else if (accuracy > config.maxAcceptableAccuracyMeters) {
                add(
                    IntegritySignal.lowAccuracy,
                    "Accuracy of ${accuracy.fixed(0)} m exceeds the " +
                        "${config.maxAcceptableAccuracyMeters.fixed(0)} m limit",
                )
            }
        }

        val age = nowMillis - sample.timestampMillis
        if (age > config.maxSampleAgeMillis) {
            add(IntegritySignal.staleSample, "Fix is ${age / 1000} s old")
        } else if (-age > config.maxClockSkewMillis) {
            // GNSS fixes carry satellite time. A fix "from the future" means
            // the device clock is behind, typically set back by hand.
            add(
                IntegritySignal.clockTampering,
                "Fix is timestamped ${-age / 1000} s ahead of the device clock; " +
                    "the clock may have been set back",
            )
        }

        var acceptIntoHistory = true
        val previous = history.lastOrNull()
        if (previous != null) {
            val elapsed = sample.timestampMillis - previous.timestampMillis
            if (elapsed < 0) {
                acceptIntoHistory = false
                add(IntegritySignal.timeTravel, "Fix is ${-elapsed / 1000} s older than the previous fix")
            } else if (elapsed > 0) {
                val moved = effectiveMeters(previous, sample)
                val speedKmh = moved / elapsed * 3600
                if (speedKmh > config.maxSpeedKmh && moved >= config.minImpossibleTravelMeters) {
                    add(
                        IntegritySignal.impossibleSpeed,
                        "Moved at ${speedKmh.fixed(0)} km/h since the previous fix " +
                            "(limit ${config.maxSpeedKmh.fixed(0)} km/h)",
                    )
                }
                checkSpeedMismatch(previous, sample, speedKmh, ::add)
            }
        }

        if (config.repeatedCoordinateCount > 0) {
            var identical = 1
            for (i in history.indices.reversed()) {
                val h = history[i]
                if (h.latitude != sample.latitude || h.longitude != sample.longitude) break
                identical++
            }
            if (identical >= config.repeatedCoordinateCount) {
                add(
                    IntegritySignal.repeatedCoordinates,
                    "Exact same coordinates reported $identical times in a row",
                )
            }
        }

        if (acceptIntoHistory) {
            history += sample
            while (history.size > config.historySize) history.removeAt(0)
            checkSyntheticMovement(::add)
        }
        return findings
    }

    /** Clears the history, for example on sign-out. */
    public fun reset() {
        history.clear()
    }

    private fun checkSpeedMismatch(
        previous: LocationSample,
        sample: LocationSample,
        computedKmh: Double,
        add: (IntegritySignal, String) -> Unit,
    ) {
        val before = previous.speed ?: return
        val after = sample.speed ?: return
        if (computedKmh < config.speedMismatchMinKmh) return
        val measuredKmh = max(before, after) * 3.6
        if (measuredKmh < computedKmh * config.speedMismatchRatio) {
            add(
                IntegritySignal.speedMismatch,
                "Position moved at ${computedKmh.fixed(0)} km/h but the measured " +
                    "speed was only ${measuredKmh.fixed(1)} km/h",
            )
        }
    }

    private fun checkSyntheticMovement(add: (IntegritySignal, String) -> Unit) {
        val window = config.syntheticWindow
        if (window < 4 || history.size < window) return
        val points = history.subList(history.size - window, history.size)

        val speeds = ArrayList<Double>()
        val bearings = ArrayList<Double>()
        for (i in 1 until points.size) {
            val a = points[i - 1]
            val b = points[i]
            val ms = b.timestampMillis - a.timestampMillis
            if (ms <= 0) return
            val speed = GeoMath.haversineMeters(a.coordinate, b.coordinate) / ms * 1000
            // Only judge real movement; standing still is covered elsewhere.
            if (speed < MIN_MOVING_SPEED_MS) return
            speeds += speed
            bearings += GeoMath.bearingDegrees(a.coordinate, b.coordinate)
        }

        val mean = speeds.reduce { a, b -> a + b } / speeds.size
        val variance = speeds.map { (it - mean) * (it - mean) }.reduce { a, b -> a + b } / speeds.size
        val variation = sqrt(variance) / mean

        var maxTurn = 0.0
        for (i in 1 until bearings.size) {
            val turn = (bearings[i] - bearings[i - 1] + 540).mod(360.0) - 180
            maxTurn = max(maxTurn, abs(turn))
        }

        if (variation <= config.syntheticMaxSpeedVariation &&
            maxTurn <= config.syntheticMaxBearingDeviation
        ) {
            add(
                IntegritySignal.syntheticMovement,
                "Last ${speeds.size} segments moved at a constant ${(mean * 3.6).fixed(1)} km/h " +
                    "(±${(variation * 100).fixed(2)}%) in a straight line " +
                    "(max turn ${maxTurn.fixed(2)}°)",
            )
        }
    }

    /** Distance between two samples minus both accuracy radii. */
    private fun effectiveMeters(a: LocationSample, b: LocationSample): Double {
        val distance = GeoMath.haversineMeters(a.coordinate, b.coordinate)
        val uncertainty = (a.accuracy ?: 0.0) + (b.accuracy ?: 0.0)
        return max(0.0, distance - uncertainty)
    }

    private companion object {
        /** About 7 km/h: slower segments are dominated by GPS noise. */
        const val MIN_MOVING_SPEED_MS = 2.0
    }
}
