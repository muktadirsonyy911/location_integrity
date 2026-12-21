import 'dart:math' as math;

import 'models.dart';

const double _earthRadiusMeters = 6371008.8;

double _rad(double degrees) => degrees * math.pi / 180;

/// Great-circle distance between [a] and [b] in meters (haversine formula).
double haversineMeters(GeoCoordinate a, GeoCoordinate b) {
  final dLat = _rad(b.latitude - a.latitude);
  final dLon = _rad(b.longitude - a.longitude);
  final sinLat = math.sin(dLat / 2);
  final sinLon = math.sin(dLon / 2);
  final h = sinLat * sinLat +
      math.cos(_rad(a.latitude)) * math.cos(_rad(b.latitude)) * sinLon * sinLon;
  return 2 * _earthRadiusMeters * math.atan2(math.sqrt(h), math.sqrt(1 - h));
}

/// Ray-casting point-in-polygon test.
///
/// Treats coordinates as planar, which is accurate for geofences of a few
/// kilometers. Polygons crossing the antimeridian are not supported.
bool pointInPolygon(GeoCoordinate point, List<GeoCoordinate> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final pi = polygon[i];
    final pj = polygon[j];
    final crosses =
        (pi.latitude > point.latitude) != (pj.latitude > point.latitude);
    if (crosses) {
      final lonAtLat = (pj.longitude - pi.longitude) *
              (point.latitude - pi.latitude) /
              (pj.latitude - pi.latitude) +
          pi.longitude;
      if (point.longitude < lonAtLat) inside = !inside;
    }
  }
  return inside;
}

/// Approximate distance in meters from [p] to the segment [a]–[b], using a
/// local equirectangular projection centred on [p].
double distanceToSegmentMeters(
  GeoCoordinate p,
  GeoCoordinate a,
  GeoCoordinate b,
) {
  final metersPerDegLat = _earthRadiusMeters * math.pi / 180;
  final metersPerDegLon = metersPerDegLat * math.cos(_rad(p.latitude));

  final ax = (a.longitude - p.longitude) * metersPerDegLon;
  final ay = (a.latitude - p.latitude) * metersPerDegLat;
  final bx = (b.longitude - p.longitude) * metersPerDegLon;
  final by = (b.latitude - p.latitude) * metersPerDegLat;

  final dx = bx - ax;
  final dy = by - ay;
  final lengthSq = dx * dx + dy * dy;
  // Project the origin (p) onto the segment and clamp to its ends.
  final t =
      lengthSq == 0 ? 0.0 : ((-ax * dx - ay * dy) / lengthSq).clamp(0.0, 1.0);
  final cx = ax + t * dx;
  final cy = ay + t * dy;
  return math.sqrt(cx * cx + cy * cy);
}

/// Initial great-circle bearing from [a] to [b] in degrees, 0–360 clockwise
/// from north.
double bearingDegrees(GeoCoordinate a, GeoCoordinate b) {
  final lat1 = _rad(a.latitude);
  final lat2 = _rad(b.latitude);
  final dLon = _rad(b.longitude - a.longitude);
  final y = math.sin(dLon) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) -
      math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}
