package dev.muktadir.locationintegrity

/** An area a location is expected to be inside, such as an office or outlet. */
public sealed class Geofence {
    /**
     * Whether [point] is inside. [toleranceMeters] forgives GPS error: a point
     * up to this far outside the boundary still counts as inside.
     */
    public abstract fun contains(point: GeoCoordinate, toleranceMeters: Double): Boolean

    /** Whether [point] is inside, with no tolerance. */
    public fun contains(point: GeoCoordinate): Boolean = contains(point, 0.0)
}

/** A circle around [center] with [radiusMeters]. */
public class CircularGeofence(
    public val center: GeoCoordinate,
    public val radiusMeters: Double,
) : Geofence() {
    init {
        require(radiusMeters > 0) { "radiusMeters must be positive" }
    }

    override fun contains(point: GeoCoordinate, toleranceMeters: Double): Boolean =
        GeoMath.haversineMeters(center, point) <= radiusMeters + toleranceMeters
}

/** A polygon, clockwise or anticlockwise, closed automatically. */
public class PolygonGeofence(vertices: List<GeoCoordinate>) : Geofence() {
    /** The polygon's vertices. */
    public val vertices: List<GeoCoordinate> = vertices.toList()

    init {
        require(vertices.size >= 3) { "A polygon needs at least 3 vertices" }
    }

    override fun contains(point: GeoCoordinate, toleranceMeters: Double): Boolean {
        if (GeoMath.pointInPolygon(point, vertices)) return true
        if (toleranceMeters <= 0) return false
        var nearest = Double.POSITIVE_INFINITY
        for (i in vertices.indices) {
            val a = vertices[i]
            val b = vertices[(i + 1) % vertices.size]
            nearest = minOf(nearest, GeoMath.distanceToSegmentMeters(point, a, b))
        }
        return nearest <= toleranceMeters
    }
}
