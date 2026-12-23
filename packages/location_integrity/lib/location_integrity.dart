/// Detect fake GPS, impossible travel, spoofing apps and compromised devices,
/// and combine them into a single weighted risk score.
///
/// ```dart
/// final integrity = LocationIntegrity();
/// final report = await integrity.verify(sample, geofence: officeFence);
/// if (!report.isTrusted) { /* block or flag the check-in */ }
/// ```
library;

export 'src/attestation.dart';
export 'src/check_in.dart';
export 'src/config.dart';
export 'src/dart_only_plugin.dart';
export 'src/device_integrity.dart';
export 'src/geo_math.dart' show haversineMeters;
export 'src/geofence.dart';
export 'src/location_analyzer.dart';
export 'src/location_integrity_impl.dart';
export 'src/models.dart';
export 'src/native_checker.dart';
export 'src/report.dart';
