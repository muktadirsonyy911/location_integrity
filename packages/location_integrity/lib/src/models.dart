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
