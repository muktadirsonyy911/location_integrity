package dev.muktadir.locationintegrity

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** Geodesy helpers, identical to the Flutter package's. */
public object GeoMath {
    private const val EARTH_RADIUS_METERS = 6371008.8

    private fun rad(degrees: Double) = degrees * Math.PI / 180

    /** Great-circle distance between [a] and [b] in meters (haversine). */
    @JvmStatic
    public fun haversineMeters(a: GeoCoordinate, b: GeoCoordinate): Double {
        val dLat = rad(b.latitude - a.latitude)
        val dLon = rad(b.longitude - a.longitude)
        val sinLat = sin(dLat / 2)
        val sinLon = sin(dLon / 2)
        val h = sinLat * sinLat + cos(rad(a.latitude)) * cos(rad(b.latitude)) * sinLon * sinLon
        return 2 * EARTH_RADIUS_METERS * atan2(sqrt(h), sqrt(1 - h))
    }

    /** Initial bearing from [a] to [b] in degrees, 0–360 clockwise from north. */
    @JvmStatic
    public fun bearingDegrees(a: GeoCoordinate, b: GeoCoordinate): Double {
        val lat1 = rad(a.latitude)
        val lat2 = rad(b.latitude)
        val dLon = rad(b.longitude - a.longitude)
        val y = sin(dLon) * cos(lat2)
        val x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180 / Math.PI + 360).mod(360.0)
    }

    /** Ray-casting point-in-polygon test, planar. */
    @JvmStatic
    public fun pointInPolygon(point: GeoCoordinate, polygon: List<GeoCoordinate>): Boolean {
        var inside = false
        var j = polygon.size - 1
        for (i in polygon.indices) {
            val pi = polygon[i]
            val pj = polygon[j]
            val crosses = (pi.latitude > point.latitude) != (pj.latitude > point.latitude)
            if (crosses) {
                val lonAtLat = (pj.longitude - pi.longitude) * (point.latitude - pi.latitude) /
                    (pj.latitude - pi.latitude) + pi.longitude
                if (point.longitude < lonAtLat) inside = !inside
            }
            j = i
        }
        return inside
    }

    /** Approximate distance in meters from [p] to the segment [a]–[b]. */
    @JvmStatic
    public fun distanceToSegmentMeters(p: GeoCoordinate, a: GeoCoordinate, b: GeoCoordinate): Double {
        val metersPerDegLat = EARTH_RADIUS_METERS * Math.PI / 180
        val metersPerDegLon = metersPerDegLat * cos(rad(p.latitude))
        val ax = (a.longitude - p.longitude) * metersPerDegLon
        val ay = (a.latitude - p.latitude) * metersPerDegLat
        val bx = (b.longitude - p.longitude) * metersPerDegLon
        val by = (b.latitude - p.latitude) * metersPerDegLat
        val dx = bx - ax
        val dy = by - ay
        val lengthSq = dx * dx + dy * dy
        val t = if (lengthSq == 0.0) 0.0 else ((-ax * dx - ay * dy) / lengthSq).coerceIn(0.0, 1.0)
        val cx = ax + t * dx
        val cy = ay + t * dy
        return sqrt(cx * cx + cy * cy)
    }
}
