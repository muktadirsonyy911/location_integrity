import Foundation

/// Geodesy helpers, identical to the other platforms'.
public enum GeoMath {
    private static let earthRadiusMeters = 6371008.8

    private static func rad(_ degrees: Double) -> Double { degrees * Double.pi / 180 }

    /// Great-circle distance between `a` and `b` in meters (haversine).
    public static func haversineMeters(_ a: GeoCoordinate, _ b: GeoCoordinate) -> Double {
        let dLat = rad(b.latitude - a.latitude)
        let dLon = rad(b.longitude - a.longitude)
        let sinLat = sin(dLat / 2)
        let sinLon = sin(dLon / 2)
        let h = sinLat * sinLat + cos(rad(a.latitude)) * cos(rad(b.latitude)) * sinLon * sinLon
        return 2 * earthRadiusMeters * atan2(sqrt(h), sqrt(1 - h))
    }

    /// Initial bearing from `a` to `b` in degrees, 0–360 clockwise from north.
    public static func bearingDegrees(_ a: GeoCoordinate, _ b: GeoCoordinate) -> Double {
        let lat1 = rad(a.latitude)
        let lat2 = rad(b.latitude)
        let dLon = rad(b.longitude - a.longitude)
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return positiveRemainder(atan2(y, x) * 180 / Double.pi + 360, 360)
    }

    /// Ray-casting point-in-polygon test, planar.
    public static func pointInPolygon(_ point: GeoCoordinate, _ polygon: [GeoCoordinate]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let pi = polygon[i]
            let pj = polygon[j]
            if (pi.latitude > point.latitude) != (pj.latitude > point.latitude) {
                let lonAtLat = (pj.longitude - pi.longitude) * (point.latitude - pi.latitude)
                    / (pj.latitude - pi.latitude) + pi.longitude
                if point.longitude < lonAtLat { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Approximate distance in meters from `p` to the segment `a`–`b`.
    public static func distanceToSegmentMeters(
        _ p: GeoCoordinate, _ a: GeoCoordinate, _ b: GeoCoordinate
    ) -> Double {
        let metersPerDegLat = earthRadiusMeters * Double.pi / 180
        let metersPerDegLon = metersPerDegLat * cos(rad(p.latitude))
        let ax = (a.longitude - p.longitude) * metersPerDegLon
        let ay = (a.latitude - p.latitude) * metersPerDegLat
        let bx = (b.longitude - p.longitude) * metersPerDegLon
        let by = (b.latitude - p.latitude) * metersPerDegLat
        let dx = bx - ax
        let dy = by - ay
        let lengthSq = dx * dx + dy * dy
        let t = lengthSq == 0 ? 0.0 : min(max((-ax * dx - ay * dy) / lengthSq, 0), 1)
        let cx = ax + t * dx
        let cy = ay + t * dy
        return sqrt(cx * cx + cy * cy)
    }

    /// Like Dart's `%`: the result is never negative.
    static func positiveRemainder(_ x: Double, _ m: Double) -> Double {
        let r = x.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }
}

/// An area a location is expected to be inside, such as an office or outlet.
public protocol Geofence: Sendable {
    /// Whether `point` is inside. `toleranceMeters` forgives GPS error: a
    /// point up to this far outside the boundary still counts as inside.
    func contains(_ point: GeoCoordinate, toleranceMeters: Double) -> Bool
}

extension Geofence {
    /// Whether `point` is inside, with no tolerance.
    public func contains(_ point: GeoCoordinate) -> Bool { contains(point, toleranceMeters: 0) }
}

/// A circle around `center` with `radiusMeters`.
public struct CircularGeofence: Geofence {
    public let center: GeoCoordinate
    public let radiusMeters: Double

    public init(center: GeoCoordinate, radiusMeters: Double) {
        precondition(radiusMeters > 0, "radiusMeters must be positive")
        self.center = center
        self.radiusMeters = radiusMeters
    }

    public func contains(_ point: GeoCoordinate, toleranceMeters: Double) -> Bool {
        GeoMath.haversineMeters(center, point) <= radiusMeters + toleranceMeters
    }
}

/// A polygon, clockwise or anticlockwise, closed automatically.
public struct PolygonGeofence: Geofence {
    public let vertices: [GeoCoordinate]

    public init(vertices: [GeoCoordinate]) {
        precondition(vertices.count >= 3, "A polygon needs at least 3 vertices")
        self.vertices = vertices
    }

    public func contains(_ point: GeoCoordinate, toleranceMeters: Double) -> Bool {
        if GeoMath.pointInPolygon(point, vertices) { return true }
        if toleranceMeters <= 0 { return false }
        var nearest = Double.infinity
        for i in vertices.indices {
            let a = vertices[i]
            let b = vertices[(i + 1) % vertices.count]
            nearest = min(nearest, GeoMath.distanceToSegmentMeters(point, a, b))
        }
        return nearest <= toleranceMeters
    }
}
