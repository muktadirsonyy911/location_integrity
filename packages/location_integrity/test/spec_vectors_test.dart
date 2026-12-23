// Shared test vectors for the native Kotlin and Swift libraries.
//
// The Dart analyzer is the reference implementation. This test runs the
// scenarios below through it and compares the result with
// spec/test-vectors.json, which the Kotlin and Swift test suites also read,
// so every platform must produce exactly the same findings, messages,
// scores and geofence results.
//
// After an intended behaviour change, regenerate the file:
//   flutter test test/spec_vectors_test.dart --dart-define=UPDATE_VECTORS=true
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';
// ignore: implementation_imports
import 'package:location_integrity/src/geo_math.dart' show bearingDegrees;

const _update = bool.fromEnvironment('UPDATE_VECTORS');
final _file = File('../../spec/test-vectors.json');

final _t0 = DateTime.utc(2026, 1, 1, 9);

/// One step of a scenario: a sample, the device clock when it is analyzed,
/// and optionally a geofence to check.
class _Step {
  _Step(this.sample, {DateTime? now, this.geofence})
      : now = now ?? sample.timestamp;
  final LocationSample sample;
  final DateTime now;
  final Map<String, Object?>? geofence;
}

LocationSample _s(
  double lat,
  double lng, {
  int seconds = 0,
  double? accuracy = 8,
  bool? mocked,
  double? speed,
}) =>
    LocationSample(
      latitude: lat,
      longitude: lng,
      timestamp: _t0.add(Duration(seconds: seconds)),
      accuracy: accuracy,
      isMocked: mocked,
      speed: speed,
    );

const _office = {
  'type': 'circle',
  'center': {'lat': 23.8103, 'lng': 90.4125},
  'radiusMeters': 100.0,
};

Map<String, List<_Step>> _scenarios() => {
      'clean walk into the office': [
        _Step(_s(23.8095, 90.4125), geofence: _office),
        _Step(_s(23.8099, 90.4125, seconds: 30), geofence: _office),
        _Step(_s(23.8103, 90.4125, seconds: 60), geofence: _office),
      ],
      'mock flag with perfect accuracy': [
        _Step(_s(23.8103, 90.4125, accuracy: 0, mocked: true)),
      ],
      'poor accuracy': [
        _Step(_s(23.8103, 90.4125, accuracy: 150)),
      ],
      'unknown accuracy': [
        _Step(_s(23.8103, 90.4125, accuracy: null)),
      ],
      'stale fix': [
        _Step(_s(23.8103, 90.4125), now: _t0.add(const Duration(minutes: 3))),
      ],
      'clock set back 45 minutes': [
        _Step(_s(23.8103, 90.4125, seconds: 2700), now: _t0),
      ],
      'fix older than the previous one': [
        _Step(_s(23.8103, 90.4125, seconds: 60)),
        _Step(_s(23.8104, 90.4125, seconds: 30),
            now: _t0.add(const Duration(seconds: 70))),
        // The rejected fix is not kept: this one is compared with the first.
        _Step(_s(23.8105, 90.4125, seconds: 90)),
      ],
      'teleport Chattogram to Dhaka in 2 minutes': [
        _Step(_s(22.3569, 91.7832)),
        _Step(_s(23.8103, 90.4125, seconds: 120)),
      ],
      'short GPS jump is not impossible speed': [
        _Step(_s(23.8103, 90.4125, accuracy: 2)),
        _Step(_s(23.8113, 90.4125, seconds: 1, accuracy: 2)),
      ],
      'long jump is impossible speed': [
        _Step(_s(23.8103, 90.4125, accuracy: 2)),
        _Step(_s(23.8213, 90.4125, seconds: 3, accuracy: 2)),
      ],
      'pin moves at 60 km/h with zero measured speed': [
        _Step(_s(23.8000, 90.4125, speed: 0)),
        _Step(_s(23.8018, 90.4125, seconds: 10, speed: 0)),
      ],
      'driving with matching measured speed': [
        _Step(_s(23.8000, 90.4125, speed: 16)),
        _Step(_s(23.8018, 90.4125, seconds: 10, speed: 17)),
      ],
      'joystick spoofer: constant speed, straight line': [
        for (var i = 0; i < 8; i++)
          _Step(_s(23.8033 + i * 0.001, 90.4125, seconds: 5 * i, speed: 22)),
      ],
      'real drive with turns and speed changes': [
        _Step(_s(23.8000, 90.4000)),
        _Step(_s(23.8009, 90.4006, seconds: 5)),
        _Step(_s(23.8016, 90.4015, seconds: 10)),
        _Step(_s(23.8020, 90.4027, seconds: 15)),
        _Step(_s(23.8031, 90.4033, seconds: 20)),
        _Step(_s(23.8038, 90.4046, seconds: 25)),
        _Step(_s(23.8050, 90.4050, seconds: 30)),
      ],
      'same coordinates five times': [
        for (var i = 0; i < 6; i++)
          _Step(_s(23.8103, 90.4125, seconds: 10 * i)),
      ],
      'stationary but jittering GPS': [
        _Step(_s(23.81030, 90.41250)),
        _Step(_s(23.81031, 90.41249, seconds: 10)),
        _Step(_s(23.81029, 90.41251, seconds: 20)),
        _Step(_s(23.81030, 90.41252, seconds: 30)),
        _Step(_s(23.81032, 90.41250, seconds: 40)),
      ],
      'outside a polygon outlet, within tolerance': [
        _Step(_s(23.8103, 90.41265, accuracy: 20), geofence: {
          'type': 'polygon',
          'vertices': [
            {'lat': 23.8100, 'lng': 90.4120},
            {'lat': 23.8106, 'lng': 90.4120},
            {'lat': 23.8106, 'lng': 90.4126},
            {'lat': 23.8100, 'lng': 90.4126},
          ],
        }),
      ],
      'outside a polygon outlet, beyond tolerance': [
        _Step(_s(23.8103, 90.4135, accuracy: 20), geofence: {
          'type': 'polygon',
          'vertices': [
            {'lat': 23.8100, 'lng': 90.4120},
            {'lat': 23.8106, 'lng': 90.4120},
            {'lat': 23.8106, 'lng': 90.4126},
            {'lat': 23.8100, 'lng': 90.4126},
          ],
        }),
      ],
      'far outside the office': [
        _Step(_s(23.8203, 90.4125, accuracy: 30), geofence: _office),
      ],
    };

/// Scenarios run with a non-default configuration.
final Map<String, (Map<String, Object?>, List<_Step>)> _configured = {
  'custom weights and thresholds': (
    {
      'weights': {'mockLocation': 80, 'suspiciousAccuracy': 5},
      'mediumRiskThreshold': 20,
      'highRiskThreshold': 90,
    },
    [_Step(_s(23.8103, 90.4125, accuracy: 0.5, mocked: true))],
  ),
  'repeated coordinate check disabled': (
    {'repeatedCoordinateCount': 0},
    [for (var i = 0; i < 6; i++) _Step(_s(23.8103, 90.4125, seconds: 10 * i))],
  ),
  'strict speed limit': (
    {'maxSpeedKmh': 100, 'minImpossibleTravelMeters': 100},
    [
      _Step(_s(23.8000, 90.4125, accuracy: 5)),
      _Step(_s(23.8045, 90.4125, seconds: 10, accuracy: 5)),
    ],
  ),
  'synthetic check disabled': (
    {'syntheticWindow': 0},
    [
      for (var i = 0; i < 8; i++)
        _Step(_s(23.8033 + i * 0.001, 90.4125, seconds: 5 * i, speed: 22)),
    ],
  ),
  'short history': (
    {'historySize': 2, 'repeatedCoordinateCount': 3},
    [for (var i = 0; i < 4; i++) _Step(_s(23.8103, 90.4125, seconds: 10 * i))],
  ),
  'longer allowed age and skew': (
    {'maxSampleAgeSeconds': 600, 'maxClockSkewSeconds': 3600},
    [
      _Step(_s(23.8103, 90.4125), now: _t0.add(const Duration(minutes: 5))),
      _Step(_s(23.8103, 90.4126, seconds: 2700 + 300),
          now: _t0.add(const Duration(minutes: 5))),
    ],
  ),
};

IntegrityConfig _config(Map<String, Object?> json) {
  int? i(String k) => json[k] as int?;
  double? d(String k) => (json[k] as num?)?.toDouble();
  const base = IntegrityConfig();
  return IntegrityConfig(
    maxSpeedKmh: d('maxSpeedKmh') ?? base.maxSpeedKmh,
    minImpossibleTravelMeters:
        d('minImpossibleTravelMeters') ?? base.minImpossibleTravelMeters,
    maxAcceptableAccuracyMeters:
        d('maxAcceptableAccuracyMeters') ?? base.maxAcceptableAccuracyMeters,
    minPlausibleAccuracyMeters:
        d('minPlausibleAccuracyMeters') ?? base.minPlausibleAccuracyMeters,
    repeatedCoordinateCount:
        i('repeatedCoordinateCount') ?? base.repeatedCoordinateCount,
    maxSampleAge: i('maxSampleAgeSeconds') == null
        ? base.maxSampleAge
        : Duration(seconds: i('maxSampleAgeSeconds')!),
    historySize: i('historySize') ?? base.historySize,
    maxGeofenceToleranceMeters:
        d('maxGeofenceToleranceMeters') ?? base.maxGeofenceToleranceMeters,
    mediumRiskThreshold: i('mediumRiskThreshold') ?? base.mediumRiskThreshold,
    highRiskThreshold: i('highRiskThreshold') ?? base.highRiskThreshold,
    weights: {
      for (final e in ((json['weights'] as Map?) ?? {}).entries)
        IntegritySignal.values.byName(e.key as String): e.value as int,
    },
    maxClockSkew: i('maxClockSkewSeconds') == null
        ? base.maxClockSkew
        : Duration(seconds: i('maxClockSkewSeconds')!),
    speedMismatchMinKmh: d('speedMismatchMinKmh') ?? base.speedMismatchMinKmh,
    speedMismatchRatio: d('speedMismatchRatio') ?? base.speedMismatchRatio,
    syntheticWindow: i('syntheticWindow') ?? base.syntheticWindow,
    syntheticMaxSpeedVariation:
        d('syntheticMaxSpeedVariation') ?? base.syntheticMaxSpeedVariation,
    syntheticMaxBearingDeviation:
        d('syntheticMaxBearingDeviation') ?? base.syntheticMaxBearingDeviation,
  );
}

Geofence _geofence(Map<String, Object?> json) {
  GeoCoordinate c(Object? p) {
    final m = p! as Map;
    return GeoCoordinate(
        (m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
  }

  return switch (json['type']) {
    'circle' => CircularGeofence(
        center: c(json['center']),
        radiusMeters: (json['radiusMeters']! as num).toDouble(),
      ),
    _ => PolygonGeofence([for (final v in json['vertices']! as List) c(v)]),
  };
}

Map<String, Object?> _runCase(
  String name,
  Map<String, Object?> configJson,
  List<_Step> steps,
) {
  final config = _config(configJson);
  final analyzer = LocationAnalyzer(config: config);
  return {
    'name': name,
    'config': configJson,
    'steps': [
      for (final step in steps)
        () {
          final findings = analyzer.analyze(step.sample, now: step.now);
          bool? inside;
          if (step.geofence != null) {
            final accuracy = step.sample.accuracy ?? 0;
            inside = _geofence(step.geofence!).contains(
              step.sample.coordinate,
              toleranceMeters: accuracy < config.maxGeofenceToleranceMeters
                  ? accuracy
                  : config.maxGeofenceToleranceMeters,
            );
          }
          final report = IntegrityReport.fromFindings(
            findings,
            config: config,
            insideGeofence: inside,
          );
          return {
            'sample': step.sample.toJson(),
            'now': step.now.toUtc().toIso8601String(),
            if (step.geofence != null) 'geofence': step.geofence,
            'expect': {
              'findings': [for (final f in findings) f.toJson()],
              'riskScore': report.riskScore,
              'riskLevel': report.riskLevel.name,
              'summary': report.summary,
              if (inside != null) 'insideGeofence': inside,
            },
          };
        }(),
    ],
  };
}

Map<String, Object?> _deviceCases() {
  const config = IntegrityConfig();
  Map<String, Object?> one(String name, DeviceIntegrity device) => {
        'name': name,
        'device': device.toJson(),
        'expect': [for (final f in device.toFindings(config)) f.toJson()],
      };
  return {
    'cases': [
      one('clean device', const DeviceIntegrity()),
      one('unavailable', DeviceIntegrity.unavailable),
      one(
        'everything detected',
        const DeviceIntegrity(
          isRooted: true,
          isEmulator: true,
          isDeveloperMode: true,
          isDebuggerAttached: true,
          isHooked: true,
          spoofingApps: ['com.lexa.fakegps', 'com.rosteam.gpsemulator'],
          activeMockApps: ['com.lexa.fakegps'],
          isAutoTimeDisabled: true,
          details: ['su binary at /system/xbin/su', 'Frida port 27042 open'],
        ),
      ),
    ],
  };
}

Map<String, Object?> _geoMath() {
  const pairs = [
    ((23.8103, 90.4125), (22.3569, 91.7832)),
    ((51.5074, -0.1278), (40.7128, -74.0060)),
    ((-33.8688, 151.2093), (35.6762, 139.6503)),
    ((0.0, 179.9), (0.0, -179.9)),
    ((23.8103, 90.4125), (23.8103, 90.4125)),
  ];
  return {
    'tolerance': 1e-6,
    'cases': [
      for (final ((lat1, lng1), (lat2, lng2)) in pairs)
        {
          'a': {'lat': lat1, 'lng': lng1},
          'b': {'lat': lat2, 'lng': lng2},
          'distanceMeters': haversineMeters(
              GeoCoordinate(lat1, lng1), GeoCoordinate(lat2, lng2)),
          'bearingDegrees': bearingDegrees(
              GeoCoordinate(lat1, lng1), GeoCoordinate(lat2, lng2)),
        },
    ],
  };
}

Map<String, Object?> _generate() => {
      'description': 'Shared test vectors for location_integrity. Generated '
          'by packages/location_integrity/test/spec_vectors_test.dart from '
          'the Dart reference implementation. Do not edit by hand.',
      'version': 1,
      'defaults': {
        'weights': {
          for (final s in IntegritySignal.values) s.name: s.defaultWeight,
        },
      },
      'analyzer': [
        for (final e in _scenarios().entries)
          _runCase(e.key, const {}, e.value),
        for (final e in _configured.entries)
          _runCase(e.key, e.value.$1, e.value.$2),
      ],
      'device': _deviceCases(),
      'geoMath': _geoMath(),
    };

void main() {
  test('Dart reference matches spec/test-vectors.json', () {
    final generated =
        '${const JsonEncoder.withIndent('  ').convert(_generate())}\n';
    if (_update || !_file.existsSync()) {
      _file.writeAsStringSync(generated);
      markTestSkipped('Wrote ${_file.path}');
      return;
    }
    expect(
      generated,
      _file.readAsStringSync(),
      reason: 'The Dart analyzer no longer matches the shared vectors. If '
          'the change is intended, regenerate them with '
          '--dart-define=UPDATE_VECTORS=true and update Kotlin and Swift.',
    );
  });
}
