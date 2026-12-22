// Runs the real native checks on a device, emulator or simulator.
//
//   cd example
//   flutter test integration_test --dart-define=EXPECT_EMULATOR=true   # emulator/simulator
//   flutter test integration_test --dart-define=EXPECT_EMULATOR=false  # real phone
//
// Without EXPECT_EMULATOR the emulator assertion is skipped and the detected
// value is only printed.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:location_integrity/location_integrity.dart';

const _expectEmulator = String.fromEnvironment('EXPECT_EMULATOR');

// Android setting checks, prepared with adb before the run (see README):
//   adb shell appops set <package> android:mock_location allow
//   adb shell settings put global auto_time 0
const _mockAppPackage = String.fromEnvironment('MOCK_APP_PACKAGE');
const _expectAutoTimeOff = String.fromEnvironment('EXPECT_AUTO_TIME_OFF');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native plugin is registered and answers', (_) async {
    final device = await LocationIntegrity().checkDevice();
    // ignore: avoid_print
    print('Native result: $device\nDetails: ${device.details}');

    expect(device.available, isTrue,
        reason: 'The native side did not answer: ${device.details}');
  });

  testWidgets('emulator detection matches EXPECT_EMULATOR', (_) async {
    final device = await LocationIntegrity().checkDevice();
    expect(device.isEmulator, _expectEmulator == 'true',
        reason: 'Detected isEmulator=${device.isEmulator}; '
            'details: ${device.details}');
  }, skip: _expectEmulator != 'true' && _expectEmulator != 'false');

  testWidgets('a clean, accurate sample gets a valid report', (_) async {
    final integrity = LocationIntegrity();
    final now = DateTime.now();
    const office = GeoCoordinate(23.7808, 90.4072);

    final report = await integrity.verify(
      LocationSample(
        latitude: office.latitude,
        longitude: office.longitude,
        accuracy: 12,
        timestamp: now,
        isMocked: false,
      ),
      geofence: const CircularGeofence(center: office, radiusMeters: 100),
    );

    expect(report.insideGeofence, isTrue);
    expect(report.device, isNotNull);
    expect(report.riskScore, inInclusiveRange(0, 100));
    // On a clean device only device findings can appear, never location ones.
    expect(report.has(IntegritySignal.mockLocation), isFalse);
    expect(report.has(IntegritySignal.impossibleSpeed), isFalse);
    if (_expectEmulator == 'true') {
      expect(report.has(IntegritySignal.emulator), isTrue);
    }
  });

  testWidgets('a teleport is flagged end to end', (_) async {
    final integrity = LocationIntegrity();
    final start = DateTime.now().subtract(const Duration(minutes: 1));

    await integrity.verify(
      LocationSample(
          latitude: 23.7808,
          longitude: 90.4072,
          accuracy: 10,
          timestamp: start),
      includeDeviceChecks: false,
    );
    // Dhaka to Chattogram (~215 km) in one minute.
    final report = await integrity.verify(
      LocationSample(
          latitude: 22.3569,
          longitude: 91.7832,
          accuracy: 10,
          timestamp: start.add(const Duration(minutes: 1))),
      includeDeviceChecks: false,
    );

    expect(report.has(IntegritySignal.impossibleSpeed), isTrue);
    expect(report.isTrusted, isFalse);
  });

  testWidgets('attestation availability matches the platform', (_) async {
    final platform = await ReportAttestor().supportedPlatform();
    // ignore: avoid_print
    print('Attestation platform: $platform');
    if (defaultTargetPlatform == TargetPlatform.android) {
      expect(platform, AttestationPlatform.playIntegrity);
    } else if (_expectEmulator == 'true') {
      // App Attest is not available in the iOS simulator.
      expect(platform, isNull);
    } else if (_expectEmulator == 'false') {
      expect(platform, AttestationPlatform.appAttest);
    }
  });

  testWidgets('the selected mock location app is detected', (_) async {
    final device = await LocationIntegrity(
      config: const IntegrityConfig(spoofingPackages: [_mockAppPackage]),
    ).checkDevice();
    expect(device.spoofingApps, [_mockAppPackage]);
    expect(device.activeMockApps, [_mockAppPackage],
        reason: 'details: ${device.details}');
  }, skip: _mockAppPackage.isEmpty);

  testWidgets('automatic date and time setting is read', (_) async {
    final device = await LocationIntegrity().checkDevice();
    expect(device.isAutoTimeDisabled, _expectAutoTimeOff == 'true');
  }, skip: _expectAutoTimeOff.isEmpty);

  testWidgets('Play Integrity failures come back as AttestationException',
      (_) async {
    final report = await LocationIntegrity().verify(LocationSample(
        latitude: 23.81, longitude: 90.41, timestamp: DateTime.now()));
    try {
      // Project number 1 is not linked to this app, so Google refuses it.
      await ReportAttestor(cloudProjectNumber: 1).attest(report, nonce: 'n');
      fail('Expected an AttestationException');
    } on AttestationException catch (e) {
      // ignore: avoid_print
      print('Play Integrity refused as expected: $e');
      expect(e.platformCode, isA<int>());
    }
  }, skip: defaultTargetPlatform != TargetPlatform.android);
}
