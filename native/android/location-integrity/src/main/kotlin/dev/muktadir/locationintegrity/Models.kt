package dev.muktadir.locationintegrity

import org.json.JSONObject

/** A latitude/longitude pair in decimal degrees (WGS84). */
public data class GeoCoordinate(val latitude: Double, val longitude: Double) {
    /** JSON form: `{"lat": ..., "lng": ...}`. */
    public fun toJson(): JSONObject = JSONObject().put("lat", latitude).put("lng", longitude)
}

/**
 * One location fix to be verified.
 *
 * This library does not fetch locations itself. Build a sample from the
 * location you already have, for example with [LocationSample.fromLocation]
 * for an `android.location.Location`.
 *
 * @property timestampMillis when the fix was taken, in milliseconds since the epoch.
 * @property accuracy horizontal accuracy radius in meters, or `null` when unknown.
 * @property isMocked whether the platform reported a mock provider, or `null` when unknown.
 * @property speed speed in meters per second measured by the platform (GNSS
 *   Doppler), or `null`. Leave it `null` unless it was really measured: some
 *   APIs report `0` when they have no speed, which would look like a mismatch.
 */
public data class LocationSample @JvmOverloads constructor(
    val latitude: Double,
    val longitude: Double,
    val timestampMillis: Long,
    val accuracy: Double? = null,
    val isMocked: Boolean? = null,
    val speed: Double? = null,
) {
    /** The sample's position. */
    val coordinate: GeoCoordinate get() = GeoCoordinate(latitude, longitude)

    /** JSON form, the same as the Flutter package's `LocationSample.toJson()`. */
    public fun toJson(): JSONObject = JSONObject().apply {
        put("lat", latitude)
        put("lng", longitude)
        put("timestamp", Iso8601.format(timestampMillis))
        accuracy?.let { put("accuracy", it) }
        isMocked?.let { put("isMocked", it) }
        speed?.let { put("speed", it) }
    }

    public companion object {
        /**
         * Builds a sample from an Android [android.location.Location]. Speed is
         * used only when the platform reports it as measured.
         */
        @JvmStatic
        public fun fromLocation(location: android.location.Location): LocationSample {
            val mocked = if (android.os.Build.VERSION.SDK_INT >= 31) {
                location.isMock
            } else {
                @Suppress("DEPRECATION")
                location.isFromMockProvider
            }
            val speedMeasured = location.hasSpeed() &&
                (android.os.Build.VERSION.SDK_INT < 26 ||
                    (location.hasSpeedAccuracy() && location.speedAccuracyMetersPerSecond > 0))
            return LocationSample(
                latitude = location.latitude,
                longitude = location.longitude,
                timestampMillis = location.time,
                accuracy = if (location.hasAccuracy()) location.accuracy.toDouble() else null,
                isMocked = mocked,
                speed = if (speedMeasured) location.speed.toDouble() else null,
            )
        }
    }
}

/** UTC timestamps in the same form as Dart's `toIso8601String()`. */
internal object Iso8601 {
    fun format(millis: Long): String {
        val format = java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", java.util.Locale.ROOT)
        format.timeZone = java.util.TimeZone.getTimeZone("UTC")
        return format.format(java.util.Date(millis))
    }
}

/**
 * Formats like Dart's `toStringAsFixed`: the exact binary value, rounded half
 * away from zero. Keeps messages identical on every platform.
 */
internal fun Double.fixed(digits: Int): String =
    java.math.BigDecimal(this).setScale(digits, java.math.RoundingMode.HALF_UP).toPlainString()
