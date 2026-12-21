import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';

import 'fake_attestation_bridge.dart';

class _CleanDevice implements NativeChecker {
  @override
  Future<DeviceIntegrity> checkDevice({
    List<String> spoofingPackages = const [],
  }) async =>
      const DeviceIntegrity();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final t0 = DateTime.utc(2026, 1, 1, 9);
  final sample =
      LocationSample(latitude: 23.81, longitude: 90.41, timestamp: t0);

  var challenges = 0;
  Future<String> getChallenge() async => 'challenge-${++challenges}';
  setUp(() => challenges = 0);

  LocationIntegrity integrity(FakeBridge bridge,
          {Future<void> Function(Map<String, Object?>)? register}) =>
      LocationIntegrity(
        nativeChecker: _CleanDevice(),
        attestationBridge: bridge,
        clock: () => t0,
        attestation: AttestationOptions(
          cloudProjectNumber: 42,
          getChallenge: getChallenge,
          registerDevice: register,
        ),
      );

  group('checkIn', () {
    test('Android: one call verifies and attests', () async {
      final checkIn =
          await integrity(FakeBridge(AttestationPlatform.playIntegrity))
              .checkIn(sample);

      expect(checkIn.isAttested, isTrue);
      expect(checkIn.report.isTrusted, isTrue);
      expect(checkIn.toJson()['platform'], 'playIntegrity');
      expect(checkIn.toJson()['payload'], contains('challenge-1'));
    });

    test('iOS: registers once, then only attests', () async {
      final registrations = <Map<String, Object?>>[];
      final bridge = FakeBridge(AttestationPlatform.appAttest);
      final guard =
          integrity(bridge, register: (r) async => registrations.add(r));

      final first = await guard.checkIn(sample);
      final second = await guard.checkIn(sample);

      expect(first.isAttested, isTrue);
      expect(second.isAttested, isTrue);
      expect(registrations, hasLength(1));
      expect(registrations.single['challenge'], 'challenge-1');
      expect(first.toJson()['keyId'], 'key-1');
    });

    test('iOS: a refused registration is retried on the next check-in',
        () async {
      var refuse = true;
      final bridge = FakeBridge(AttestationPlatform.appAttest);
      final guard = integrity(bridge, register: (_) async {
        if (refuse) throw Exception('server said no');
      });

      await expectLater(guard.checkIn(sample), throwsException);
      expect(bridge.keyId, isNull, reason: 'refused key is discarded');

      refuse = false;
      expect((await guard.checkIn(sample)).isAttested, isTrue);
    });

    test('unsupported devices still get a report, marked unattested', () async {
      final checkIn = await integrity(FakeBridge(null)).checkIn(sample);
      expect(checkIn.isAttested, isFalse);
      expect(checkIn.attestationError!.code, AttestationErrorCode.unsupported);
      expect(checkIn.toJson(), containsPair('platform', 'none'));
      expect(checkIn.toJson(), containsPair('reason', 'unsupported'));
      expect(checkIn.toJson()['report'], isA<Map<String, Object?>>());
    });

    test('without attestation options the report is sent plain', () async {
      final checkIn = await LocationIntegrity(
          nativeChecker: _CleanDevice(), clock: () => t0).checkIn(sample);
      expect(checkIn.toJson(), containsPair('reason', 'notConfigured'));
    });
  });

  group('LocationSample.fromGeolocator', () {
    // Shape of geolocator's Position.toJson() (geolocator_platform_interface
    // 4.5.0).
    Map<String, dynamic> position({
      double speed = 12.5,
      double speedAccuracy = 1.5,
      bool? hasSpeed,
      bool isMocked = false,
    }) =>
        {
          'longitude': 90.41,
          'latitude': 23.81,
          'timestamp': t0.millisecondsSinceEpoch,
          'accuracy': 8.0,
          'altitude': 12.0,
          'altitude_accuracy': 3.0,
          'floor': null,
          'heading': 90.0,
          'heading_accuracy': 5.0,
          'speed': speed,
          'speed_accuracy': speedAccuracy,
          'is_mocked': isMocked,
          if (hasSpeed != null) 'has_speed': hasSpeed,
          'has_accuracy': true,
        };

    test('maps the fields', () {
      final s = LocationSample.fromGeolocator(position(isMocked: true));
      expect(s.latitude, 23.81);
      expect(s.longitude, 90.41);
      expect(s.timestamp, t0);
      expect(s.accuracy, 8.0);
      expect(s.isMocked, isTrue);
      expect(s.speed, 12.5);
    });

    test('ignores speed that was not measured', () {
      expect(
          LocationSample.fromGeolocator(position(speed: 0, hasSpeed: false))
              .speed,
          isNull);
      // Older geolocator versions: no has_speed, accuracy 0 means unknown.
      expect(
          LocationSample.fromGeolocator(position(speed: 0, speedAccuracy: 0))
              .speed,
          isNull);
    });
  });

  test('summary and reasons explain the score, most serious first', () {
    final report = IntegrityReport.fromFindings(const [
      IntegrityFinding(
          IntegritySignal.developerMode, 'Developer options on', 5),
      IntegrityFinding(IntegritySignal.mockAppActive, 'Mock app active', 55),
    ]);
    expect(report.reasons, ['Mock app active', 'Developer options on']);
    expect(report.summary,
        'High risk (60/100): Mock app active; Developer options on');
    expect(IntegrityReport.fromFindings(const []).summary,
        'Low risk (0/100): no problems found');
  });
}
