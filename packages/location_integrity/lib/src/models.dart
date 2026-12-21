import 'package:flutter/foundation.dart';

/// A latitude/longitude pair in decimal degrees (WGS84).
@immutable
class GeoCoordinate {
  /// Creates a coordinate from [latitude] and [longitude] in decimal degrees.
  const GeoCoordinate(this.latitude, this.longitude);

  /// Latitude in decimal degrees.
  final double latitude;

  /// Longitude in decimal degrees.
  final double longitude;

  @override
  bool operator ==(Object other) =>
      other is GeoCoordinate &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  /// JSON form: `{"lat": ..., "lng": ...}`.
  Map<String, Object?> toJson() => {'lat': latitude, 'lng': longitude};

  @override
  String toString() => 'GeoCoordinate($latitude, $longitude)';
}

/// One location fix to be verified.
///
/// This package does not fetch locations itself. Map the position you get
/// from your location plugin (for example `geolocator`) into a
/// [LocationSample]:
///
/// ```dart
/// final sample = LocationSample(
///   latitude: position.latitude,
///   longitude: position.longitude,
///   accuracy: position.accuracy,
///   timestamp: position.timestamp,
///   isMocked: position.isMocked,
///   // Only pass speed when it was measured; see [speed].
///   speed: position.speedAccuracy > 0 ? position.speed : null,
/// );
/// ```
@immutable
class LocationSample {
  /// Creates a location sample.
  const LocationSample({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.accuracy,
    this.isMocked,
    this.speed,
  });

  /// Creates a sample from a `geolocator` `Position`, via its `toJson()`:
  ///
  /// ```dart
  /// final position = await Geolocator.getCurrentPosition();
  /// final sample = LocationSample.fromGeolocator(position.toJson());
  /// ```
  ///
  /// Speed is only used when the platform reports it as measured, so you do
  /// not have to handle that yourself. This package does not depend on
  /// `geolocator`; it only reads the map.
  factory LocationSample.fromGeolocator(Map<String, dynamic> position) {
    double? number(String key) => (position[key] as num?)?.toDouble();
    final timestamp = position['timestamp'];

    // Newer geolocator versions say whether speed was measured; older ones
    // only give its accuracy (0 when unknown).
    final hasSpeed = position['has_speed'] as bool?;
    final speedAccuracy = number('speed_accuracy') ?? 0;
    final speedMeasured = hasSpeed ?? speedAccuracy > 0;

    return LocationSample(
      latitude: number('latitude')!,
      longitude: number('longitude')!,
      timestamp: timestamp is int
          ? DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true)
          : timestamp is DateTime
              ? timestamp
              : DateTime.now(),
      accuracy: position['has_accuracy'] == false ? null : number('accuracy'),
      isMocked: position['is_mocked'] as bool?,
      speed: speedMeasured ? number('speed') : null,
    );
  }

  /// Restores a sample written by [toJson].
  factory LocationSample.fromJson(Map<String, Object?> json) => LocationSample(
        latitude: (json['lat']! as num).toDouble(),
        longitude: (json['lng']! as num).toDouble(),
        timestamp: DateTime.parse(json['timestamp']! as String),
        accuracy: (json['accuracy'] as num?)?.toDouble(),
        isMocked: json['isMocked'] as bool?,
        speed: (json['speed'] as num?)?.toDouble(),
      );

  /// Latitude in decimal degrees.
  final double latitude;

  /// Longitude in decimal degrees.
  final double longitude;

  /// Horizontal accuracy radius in meters, if known.
  final double? accuracy;

  /// When the fix was taken.
  final DateTime timestamp;

  /// Whether the platform reported this fix as coming from a mock provider.
  /// `null` when unknown.
  final bool? isMocked;

  /// Speed in meters per second as measured by the platform (GNSS Doppler),
  /// or `null` when unknown.
  ///
  /// Leave this `null` unless the platform really measured it: some APIs
  /// report `0` when they have no speed, which would look like a mismatch.
  /// With `geolocator`, pass `position.speed` only when
  /// `position.speedAccuracy > 0`.
  final double? speed;

  /// The sample's position as a [GeoCoordinate].
  GeoCoordinate get coordinate => GeoCoordinate(latitude, longitude);

  /// JSON form, suitable for audit logs and sending to a server.
  Map<String, Object?> toJson() => {
        'lat': latitude,
        'lng': longitude,
        'timestamp': timestamp.toUtc().toIso8601String(),
        if (accuracy != null) 'accuracy': accuracy,
        if (isMocked != null) 'isMocked': isMocked,
        if (speed != null) 'speed': speed,
      };

  @override
  String toString() =>
      'LocationSample($latitude, $longitude, ±${accuracy ?? '?'}m, $timestamp)';
}
