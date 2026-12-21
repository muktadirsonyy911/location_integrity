import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';

class _FakeChecker implements NativeChecker {
  _FakeChecker([this.result = const DeviceIntegrity()]);
  final DeviceIntegrity result;

  @override
  Future<DeviceIntegrity> checkDevice({
    List<String> spoofingPackages = const [],
  }) async =>
      result;
}

void main() {
  final t0 = DateTime.utc(2026, 1, 1, 9);

  LocationSample at(
    double lat,
    double lng,
    Duration offset, {
    double accuracy = 8,
    double? speed,
  }) =>
      LocationSample(
        latitude: lat,
        longitude: lng,
        accuracy: accuracy,
        timestamp: t0.add(offset),
        speed: speed,
      );

  List<IntegritySignal> signals(List<IntegrityFinding> f) =>
      f.map((e) => e.signal).toList();

  group('clock tampering', () {
    test('a fix timestamped ahead of the device clock is flagged', () {
      final analyzer = LocationAnalyzer();
      // Device clock was set back 30 minutes; the GNSS fix has real time.
      final findings = analyzer.analyze(
        at(23.81, 90.41, Duration.zero),
        now: t0.subtract(const Duration(minutes: 30)),
      );
      expect(signals(findings), contains(IntegritySignal.clockTampering));
    });

    test('a few seconds of skew is tolerated', () {
      final analyzer = LocationAnalyzer();
      final findings = analyzer.analyze(
        at(23.81, 90.41, Duration.zero),
        now: t0.subtract(const Duration(seconds: 20)),
      );
      expect(findings, isEmpty);
    });

    test('device clock far from trusted server time is flagged once', () async {
      var deviceNow = t0;
      final integrity = LocationIntegrity(
        nativeChecker: _FakeChecker(),
        clock: () => deviceNow,
      );
      // Server says it is an hour later than the device thinks.
      integrity.syncTrustedTime(t0.add(const Duration(hours: 1)));
      expect(integrity.clockOffset, const Duration(hours: 1));

      // The fix also comes from the future, so the analyzer flags it too;
      // the signal must still count only once.
      final report = await integrity.verify(
        at(23.81, 90.41, const Duration(hours: 1)),
      );
      final clock = report.findings
          .where((f) => f.signal == IntegritySignal.clockTampering);
      expect(clock, hasLength(1));
      expect(report.checkedAt, t0.add(const Duration(hours: 1)));

      // Server-time check alone (fix timestamp matches the wrong clock).
      deviceNow = t0.add(const Duration(minutes: 1));
      integrity.reset();
      final report2 = await integrity.verify(
        at(23.81, 90.41, const Duration(minutes: 1)),
      );
      expect(report2.findings.single.message, contains('behind'));
    });

    test('small offset from server time is fine', () async {
      final integrity = LocationIntegrity(
        nativeChecker: _FakeChecker(),
        clock: () => t0,
      );
      integrity.syncTrustedTime(t0.add(const Duration(seconds: 30)));
      final report = await integrity.verify(at(23.81, 90.41, Duration.zero));
      expect(report.findings, isEmpty);
    });
  });

  group('speed mismatch', () {
    test('moving fast while the measured speed is zero is flagged', () {
      final analyzer = LocationAnalyzer();
      analyzer.analyze(at(23.8100, 90.41, Duration.zero, speed: 0), now: t0);
      // ~1.1 km in 60 s ≈ 66 km/h, but the platform says 0 m/s.
      const later = Duration(seconds: 60);
      final findings = analyzer.analyze(
        at(23.8200, 90.41, later, speed: 0),
        now: t0.add(later),
      );
      expect(signals(findings), contains(IntegritySignal.speedMismatch));
      expect(
          signals(findings), isNot(contains(IntegritySignal.impossibleSpeed)));
    });

    test('matching measured speed is not flagged', () {
      final analyzer = LocationAnalyzer();
      analyzer.analyze(at(23.8100, 90.41, Duration.zero, speed: 18), now: t0);
      const later = Duration(seconds: 60);
      final findings = analyzer.analyze(
        at(23.8200, 90.41, later, speed: 19),
        now: t0.add(later),
      );
      expect(findings, isEmpty);
    });

    test('unknown speed skips the check', () {
      final analyzer = LocationAnalyzer();
      analyzer.analyze(at(23.8100, 90.41, Duration.zero), now: t0);
      const later = Duration(seconds: 60);
      final findings = analyzer.analyze(
        at(23.8200, 90.41, later, speed: 0),
        now: t0.add(later),
      );
      expect(findings, isEmpty);
    });

    test('slow movement is ignored', () {
      final analyzer = LocationAnalyzer();
      analyzer.analyze(at(23.8100, 90.41, Duration.zero, speed: 0), now: t0);
      const later = Duration(seconds: 60);
      // ~110 m in 60 s, mostly inside GPS uncertainty.
      final findings = analyzer.analyze(
        at(23.8110, 90.41, later, speed: 0),
        now: t0.add(later),
      );
      expect(findings, isEmpty);
    });
  });

  group('synthetic movement', () {
    List<IntegrityFinding> drive(
      LocationAnalyzer analyzer,
      double Function(int i) jitterLat,
      double Function(int i) jitterLng,
    ) {
      var last = <IntegrityFinding>[];
      for (var i = 0; i < 8; i++) {
        final offset = Duration(seconds: 5 * i);
        last = analyzer.analyze(
          at(23.80 + i * 0.0005 + jitterLat(i), 90.41 + jitterLng(i), offset),
          now: t0.add(offset),
        );
      }
      return last;
    }

    test('a perfectly straight, constant-speed route is flagged', () {
      final findings = drive(LocationAnalyzer(), (_) => 0, (_) => 0);
      expect(signals(findings), contains(IntegritySignal.syntheticMovement));
    });

    test('a route with realistic GPS jitter is not flagged', () {
      final random = math.Random(42);
      // About ±3 m of noise, typical for a phone in a car.
      double noise(int _) => (random.nextDouble() - 0.5) * 0.00005;
      final findings = drive(LocationAnalyzer(), noise, noise);
      expect(signals(findings),
          isNot(contains(IntegritySignal.syntheticMovement)));
    });

    test('standing still is not judged as synthetic movement', () {
      final analyzer = LocationAnalyzer(
        config: const IntegrityConfig(repeatedCoordinateCount: 0),
      );
      for (var i = 0; i < 8; i++) {
        final offset = Duration(seconds: 5 * i);
        final findings =
            analyzer.analyze(at(23.80, 90.41, offset), now: t0.add(offset));
        expect(findings, isEmpty);
      }
    });

    test('can be disabled', () {
      final analyzer = LocationAnalyzer(
        config: const IntegrityConfig(syntheticWindow: 0),
      );
      final findings = drive(analyzer, (_) => 0, (_) => 0);
      expect(findings, isEmpty);
    });
  });

  group('device signals', () {
    test('active mock app and auto time off are reported', () async {
      final integrity = LocationIntegrity(
        nativeChecker: _FakeChecker(const DeviceIntegrity(
          spoofingApps: ['com.lexa.fakegps'],
          activeMockApps: ['com.lexa.fakegps'],
          isAutoTimeDisabled: true,
        )),
        clock: () => t0,
      );
      final report = await integrity.verify(at(23.81, 90.41, Duration.zero));
      expect(report.has(IntegritySignal.mockAppActive), isTrue);
      expect(report.has(IntegritySignal.spoofingAppInstalled), isTrue);
      expect(report.has(IntegritySignal.autoTimeDisabled), isTrue);
      expect(report.riskLevel, RiskLevel.high);
    });

    test('fromMap reads the new keys', () {
      final d = DeviceIntegrity.fromMap({
        'activeMockApps': ['a.b'],
        'isAutoTimeDisabled': true,
      });
      expect(d.activeMockApps, ['a.b']);
      expect(d.isAutoTimeDisabled, isTrue);
    });
  });

  group('JSON', () {
    test('report serializes to plain JSON', () async {
      final integrity = LocationIntegrity(
        nativeChecker: _FakeChecker(const DeviceIntegrity(isRooted: true)),
        clock: () => t0,
      );
      final report = await integrity.verify(
        at(23.81, 90.41, Duration.zero, speed: 1.5),
        geofence: const CircularGeofence(
          center: GeoCoordinate(23.81, 90.41),
          radiusMeters: 50,
        ),
      );

      final json =
          jsonDecode(jsonEncode(report.toJson())) as Map<String, Object?>;
      expect(json['schemaVersion'], 1);
      expect(json['riskScore'], report.riskScore);
      expect(json['riskLevel'], report.riskLevel.name);
      expect(json['insideGeofence'], isTrue);
      expect(json['checkedAt'], '2026-01-01T09:00:00.000Z');
      expect((json['findings']! as List).first,
          containsPair('signal', 'rootedDevice'));
      expect(json['device'], containsPair('isRooted', true));
    });

    test('LocationSample round-trips through JSON', () {
      final s = at(23.81, 90.41, Duration.zero, accuracy: 7.5, speed: 3);
      final copy = LocationSample.fromJson(
          jsonDecode(jsonEncode(s.toJson())) as Map<String, Object?>);
      expect(copy.latitude, s.latitude);
      expect(copy.longitude, s.longitude);
      expect(copy.timestamp, s.timestamp);
      expect(copy.accuracy, 7.5);
      expect(copy.speed, 3);
      expect(copy.isMocked, isNull);
    });
  });
}
