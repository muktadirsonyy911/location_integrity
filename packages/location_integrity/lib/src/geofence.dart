import 'dart:math' as math;

import 'geo_math.dart';
import 'models.dart';

/// An area a location is expected to be inside, such as an office or outlet.
sealed class Geofence {
  /// Base constructor for geofence shapes.
  const Geofence();

  /// Whether [point] is inside the fence.
  ///
  /// [toleranceMeters] forgives GPS error: a point up to this far outside the
  /// boundary still counts as inside.
  bool contains(GeoCoordinate point, {double toleranceMeters = 0});
}

/// A circular geofence around [center] with [radiusMeters].
class CircularGeofence extends Geofence {
  /// Creates a circular geofence.
  const CircularGeofence({required this.center, required this.radiusMeters})
      : assert(radiusMeters > 0, 'radiusMeters must be positive');

  /// Centre of the circle.
  final GeoCoordinate center;

  /// Radius of the circle in meters.
  final double radiusMeters;

  @override
  bool contains(GeoCoordinate point, {double toleranceMeters = 0}) =>
      haversineMeters(center, point) <= radiusMeters + toleranceMeters;
}

/// A polygon geofence. Vertices may be listed clockwise or anticlockwise and
/// the polygon is closed automatically.
class PolygonGeofence extends Geofence {
  /// Creates a polygon geofence. Throws [ArgumentError] for fewer than three
  /// vertices.
  PolygonGeofence(List<GeoCoordinate> vertices)
      : vertices = List.unmodifiable(vertices) {
    if (vertices.length < 3) {
      throw ArgumentError.value(
          vertices.length, 'vertices', 'A polygon needs at least 3 vertices');
    }
  }

  /// The polygon's vertices.
  final List<GeoCoordinate> vertices;

  @override
  bool contains(GeoCoordinate point, {double toleranceMeters = 0}) {
    if (pointInPolygon(point, vertices)) return true;
    if (toleranceMeters <= 0) return false;
    var nearest = double.infinity;
    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      nearest = math.min(nearest, distanceToSegmentMeters(point, a, b));
    }
    return nearest <= toleranceMeters;
  }
}
