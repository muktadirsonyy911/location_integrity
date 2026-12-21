import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';

class FakeNativeChecker implements NativeChecker {
  FakeNativeChecker(this.result);

  DeviceIntegrity result;
  Object? error;
  int calls = 0;

  @override
  Future<DeviceIntegrity> checkDevice({
    List<String> spoofingPackages = const [],
  }) async {
    calls++;
    final e = error;
    if (e != null) throw e;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final t0 = DateTime.utc(2026, 1, 1, 9);
  var now = t0;
  DateTime clock() => now;

  setUp(() => now = t0);

  final cleanSample = LocationSample(
    latitude: 23.8103,
    longitude: 90.4125,
    accuracy: 8,
    timestamp: t0,
  );

  test('clean device and sample is trusted', () async {
    final integrity = LocationIntegrity(
      nativeChecker: FakeNativeChecker(const DeviceIntegrity()),
      clock: clock,
    );
    final report = await integrity.verify(cleanSample);
    expect(report.findings, isEmpty);
    expect(report.riskScore, 0);
    expect(report.isTrusted, isTrue);
  });

  test('rooted device with fake GPS app is high risk', () async {
    final integrity = LocationIntegrity(
      nativeChecker: FakeNativeChecker(const DeviceIntegrity(
        isRooted: true,
        spoofingApps: ['com.lexa.fakegps'],
      )),
      clock: clock,
    );
    final report = await integrity.verify(cleanSample);
    expect(report.has(IntegritySignal.rootedDevice), isTrue);
    expect(report.has(IntegritySignal.spoofingAppInstalled), isTrue);
    expect(report.riskScore, 60);
    expect(report.riskLevel, RiskLevel.high);
  });

  test('custom weights change the score', () async {
    final integrity = LocationIntegrity(
      config: const IntegrityConfig(
        weights: {IntegritySignal.rootedDevice: 5},
      ),
      nativeChecker: FakeNativeChecker(const DeviceIntegrity(isRooted: true)),
      clock: clock,
    );
    final report = await integrity.verify(cleanSample);
    expect(report.riskScore, 5);
    expect(report.riskLevel, RiskLevel.low);
  });

  test('score is capped at 100', () async {
    final integrity = LocationIntegrity(
      nativeChecker: FakeNativeChecker(const DeviceIntegrity(
        isRooted: true,
        isEmulator: true,
        isHooked: true,
      )),
      clock: clock,
    );
    final report = await integrity.verify(LocationSample(
      latitude: 23.8103,
      longitude: 90.4125,
      accuracy: 0,
      timestamp: t0,
      isMocked: true,
    ));
    expect(report.riskScore, 100);
  });

  test('device result is cached for the configured duration', () async {
    final fake = FakeNativeChecker(const DeviceIntegrity());
    final integrity = LocationIntegrity(nativeChecker: fake, clock: clock);

    await integrity.checkDevice();
    now = t0.add(const Duration(minutes: 4));
    await integrity.checkDevice();
    expect(fake.calls, 1);

    now = t0.add(const Duration(minutes: 6));
    await integrity.checkDevice();
    expect(fake.calls, 2);

    await integrity.checkDevice(forceRefresh: true);
    expect(fake.calls, 3);
  });

  test('platform errors never throw and mark checks unavailable', () async {
    final fake = FakeNativeChecker(const DeviceIntegrity())
      ..error = PlatformException(code: 'CHECK_FAILED', message: 'boom');
    final integrity = LocationIntegrity(nativeChecker: fake, clock: clock);
    final report = await integrity.verify(cleanSample);
    expect(report.device?.available, isFalse);
    expect(report.findings, isEmpty);
  });

  test('missing plugin (web, desktop, tests) is handled', () async {
    // Uses the real channel, which has no handler in unit tests.
    final integrity = LocationIntegrity(clock: clock);
    final report = await integrity.verify(cleanSample);
    expect(report.device?.available, isFalse);
  });

  test('geofence result is reported without affecting the score', () async {
    final integrity = LocationIntegrity(
      nativeChecker: FakeNativeChecker(const DeviceIntegrity()),
      clock: clock,
    );
    const office = CircularGeofence(
      center: GeoCoordinate(22.3569, 91.7832),
      radiusMeters: 100,
    );
    final report = await integrity.verify(cleanSample, geofence: office);
    expect(report.insideGeofence, isFalse);
    expect(report.riskScore, 0);
  });

  test('DeviceIntegrity.fromMap parses channel data', () {
    final d = DeviceIntegrity.fromMap(<String, Object?>{
      'isRooted': true,
      'isEmulator': false,
      'isHooked': true,
      'spoofingApps': <Object?>['a.b.c'],
      'details': <Object?>['x'],
    });
    expect(d.isRooted, isTrue);
    expect(d.isHooked, isTrue);
    expect(d.spoofingApps, ['a.b.c']);
    expect(d.details, ['x']);
    expect(d.available, isTrue);
  });
}
