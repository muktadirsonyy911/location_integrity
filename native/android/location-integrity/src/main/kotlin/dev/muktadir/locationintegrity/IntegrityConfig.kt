package dev.muktadir.locationintegrity

/**
 * Packages of common fake-GPS apps checked by default. On Android 11+ any
 * package you add must also be declared in your app's `<queries>` element;
 * the defaults are declared by this library's manifest.
 */
public val defaultSpoofingPackages: List<String> = listOf(
    "com.lexa.fakegps",
    "com.incorporateapps.fakegps.fre",
    "com.theappninjas.fakegpsjoystick",
    "com.blogspot.newapphorizons.fakegps",
    "com.hopefactory2021.fakegpslocation",
    "com.just4funtools.fakegpslocationprofessional",
    "fake.gps.location.emulator",
    "com.mobile.fakelocation",
    "com.androidsc.fakegpsgo.pro",
    "com.rosteam.gpsemulator",
    "com.ninja.toolkit.pulse.fake.gps.pro",
)

/**
 * Tuning for [LocationIntegrity] and [LocationAnalyzer]. The defaults suit
 * attendance and field-sales apps and match the Flutter package.
 *
 * From Java, use [IntegrityConfig.builder].
 */
public data class IntegrityConfig(
    /** Travel faster than this between two samples is impossible speed. */
    val maxSpeedKmh: Double = 300.0,
    /** Impossible speed needs at least this much movement, in meters. */
    val minImpossibleTravelMeters: Double = 250.0,
    /** Samples less accurate than this are flagged as low accuracy. */
    val maxAcceptableAccuracyMeters: Double = 100.0,
    /** Samples claiming accuracy at or below this are suspicious. */
    val minPlausibleAccuracyMeters: Double = 1.0,
    /** This many identical coordinates in a row are flagged; 0 disables. */
    val repeatedCoordinateCount: Int = 5,
    /** Samples older than this are stale, in milliseconds. */
    val maxSampleAgeMillis: Long = 120_000,
    /** How many previous samples the analyzer keeps. */
    val historySize: Int = 20,
    /** Up to this much GPS error is forgiven when checking a geofence. */
    val maxGeofenceToleranceMeters: Double = 25.0,
    /** Scores at or above this are medium risk. */
    val mediumRiskThreshold: Int = 30,
    /** Scores at or above this are high risk. */
    val highRiskThreshold: Int = 60,
    /** Overrides for [IntegritySignal.defaultWeight]. */
    val weights: Map<IntegritySignal, Int> = emptyMap(),
    /** Android package names of fake-GPS apps to look for. */
    val spoofingPackages: List<String> = defaultSpoofingPackages,
    /** How long a device check result is reused, in milliseconds. */
    val deviceCheckCacheMillis: Long = 300_000,
    /** A fix this far in the future, or a clock this far off, is tampering. */
    val maxClockSkewMillis: Long = 120_000,
    /** Speed mismatch is only checked above this computed speed. */
    val speedMismatchMinKmh: Double = 30.0,
    /** Speed mismatch when the measured speed is below this fraction. */
    val speedMismatchRatio: Double = 0.25,
    /** Consecutive moving samples examined for synthetic movement; 0 disables. */
    val syntheticWindow: Int = 6,
    /** Largest speed variation (std dev / mean) still treated as synthetic. */
    val syntheticMaxSpeedVariation: Double = 0.01,
    /** Largest heading change, in degrees, still treated as synthetic. */
    val syntheticMaxBearingDeviation: Double = 0.5,
) {
    /** The weight used for [signal]. */
    public fun weightOf(signal: IntegritySignal): Int = weights[signal] ?: signal.defaultWeight

    /** The risk level for a [score]. */
    public fun levelFor(score: Int): RiskLevel = when {
        score >= highRiskThreshold -> RiskLevel.high
        score >= mediumRiskThreshold -> RiskLevel.medium
        else -> RiskLevel.low
    }

    /** A builder for Java callers. */
    public fun toBuilder(): Builder = Builder(this)

    /** Builds an [IntegrityConfig] from Java: `IntegrityConfig.builder().maxSpeedKmh(200).build()`. */
    public class Builder internal constructor(private var config: IntegrityConfig) {
        public fun maxSpeedKmh(value: Double): Builder = apply { config = config.copy(maxSpeedKmh = value) }
        public fun minImpossibleTravelMeters(value: Double): Builder = apply { config = config.copy(minImpossibleTravelMeters = value) }
        public fun maxAcceptableAccuracyMeters(value: Double): Builder = apply { config = config.copy(maxAcceptableAccuracyMeters = value) }
        public fun minPlausibleAccuracyMeters(value: Double): Builder = apply { config = config.copy(minPlausibleAccuracyMeters = value) }
        public fun repeatedCoordinateCount(value: Int): Builder = apply { config = config.copy(repeatedCoordinateCount = value) }
        public fun maxSampleAgeMillis(value: Long): Builder = apply { config = config.copy(maxSampleAgeMillis = value) }
        public fun historySize(value: Int): Builder = apply { config = config.copy(historySize = value) }
        public fun maxGeofenceToleranceMeters(value: Double): Builder = apply { config = config.copy(maxGeofenceToleranceMeters = value) }
        public fun mediumRiskThreshold(value: Int): Builder = apply { config = config.copy(mediumRiskThreshold = value) }
        public fun highRiskThreshold(value: Int): Builder = apply { config = config.copy(highRiskThreshold = value) }
        public fun weight(signal: IntegritySignal, value: Int): Builder = apply { config = config.copy(weights = config.weights + (signal to value)) }
        public fun spoofingPackages(value: List<String>): Builder = apply { config = config.copy(spoofingPackages = value) }
        public fun deviceCheckCacheMillis(value: Long): Builder = apply { config = config.copy(deviceCheckCacheMillis = value) }
        public fun maxClockSkewMillis(value: Long): Builder = apply { config = config.copy(maxClockSkewMillis = value) }
        public fun speedMismatchMinKmh(value: Double): Builder = apply { config = config.copy(speedMismatchMinKmh = value) }
        public fun speedMismatchRatio(value: Double): Builder = apply { config = config.copy(speedMismatchRatio = value) }
        public fun syntheticWindow(value: Int): Builder = apply { config = config.copy(syntheticWindow = value) }
        public fun syntheticMaxSpeedVariation(value: Double): Builder = apply { config = config.copy(syntheticMaxSpeedVariation = value) }
        public fun syntheticMaxBearingDeviation(value: Double): Builder = apply { config = config.copy(syntheticMaxBearingDeviation = value) }
        public fun build(): IntegrityConfig = config
    }

    public companion object {
        /** Starts a builder with the default values. */
        @JvmStatic
        public fun builder(): Builder = Builder(IntegrityConfig())
    }
}
