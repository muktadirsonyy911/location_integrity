import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';
import 'package:location_integrity/src/geo_math.dart';

void main() {
  const dhaka = GeoCoordinate(23.8103, 90.4125);
  const chattogram = GeoCoordinate(22.3569, 91.7832);

  group('haversineMeters', () {
    test('Dhaka to Chattogram is about 214 km', () {
      expect(haversineMeters(dhaka, chattogram), closeTo(213952, 500));
    });

    test('0.0001° of latitude is about 11 m', () {
      const north = GeoCoordinate(23.8104, 90.4125);
      expect(haversineMeters(dhaka, north), closeTo(11.12, 0.05));
    });

    test('distance to itself is zero', () {
      expect(haversineMeters(dhaka, dhaka), 0);
    });
  });

  group('pointInPolygon', () {
    final square = [
      const GeoCoordinate(23.80, 90.40),
      const GeoCoordinate(23.80, 90.42),
      const GeoCoordinate(23.82, 90.42),
      const GeoCoordinate(23.82, 90.40),
    ];

    test('detects a point inside', () {
      expect(pointInPolygon(dhaka, square), isTrue);
    });

    test('detects a point outside', () {
      expect(pointInPolygon(chattogram, square), isFalse);
    });
  });

  group('Geofence', () {
    test('circle contains a nearby point and excludes a far one', () {
      const fence = CircularGeofence(center: dhaka, radiusMeters: 50);
      expect(fence.contains(const GeoCoordinate(23.8104, 90.4125)), isTrue);
      expect(fence.contains(chattogram), isFalse);
    });

    test('circle tolerance forgives GPS error', () {
      const fence = CircularGeofence(center: dhaka, radiusMeters: 5);
      const point = GeoCoordinate(23.8104, 90.4125); // ~11 m away
      expect(fence.contains(point), isFalse);
      expect(fence.contains(point, toleranceMeters: 10), isTrue);
    });

    test('polygon tolerance uses distance to the nearest edge', () {
      final fence = PolygonGeofence(const [
        GeoCoordinate(23.8100, 90.4120),
        GeoCoordinate(23.8100, 90.4130),
        GeoCoordinate(23.8110, 90.4130),
        GeoCoordinate(23.8110, 90.4120),
      ]);
      // ~11 m south of the southern edge.
      const outside = GeoCoordinate(23.8099, 90.4125);
      expect(fence.contains(outside), isFalse);
      expect(fence.contains(outside, toleranceMeters: 15), isTrue);
      expect(fence.contains(outside, toleranceMeters: 5), isFalse);
    });

    test('polygon needs three vertices', () {
      expect(() => PolygonGeofence(const [dhaka, chattogram]),
          throwsArgumentError);
    });
  });
}
