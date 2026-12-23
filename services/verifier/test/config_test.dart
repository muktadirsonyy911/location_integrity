import 'dart:io';

import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:location_integrity_verifier/verifier_service.dart';
import 'package:test/test.dart';

const key = '0123456789abcdef0123456789abcdef';

Matcher throwsConfig(String text) => throwsA(
  isA<ConfigException>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  test('defaults with only an API key', () async {
    final config = await ServiceConfig.fromEnvironment({
      'VERIFIER_API_KEY': key,
    });
    expect(config.apiKeys, [key]);
    expect(config.port, 8080);
    expect(config.dataDir, '/data');
    expect(config.android, isFalse);
    expect(config.ios, isFalse);
    expect(config.policy.unattested, Decision.review);
    expect(config.policy.outsideGeofence, isNull);
  });

  test('an API key is required and must be long', () async {
    expect(
      ServiceConfig.fromEnvironment({}),
      throwsConfig('Set VERIFIER_API_KEY'),
    );
    expect(
      ServiceConfig.fromEnvironment({'VERIFIER_API_KEY': 'short'}),
      throwsConfig('at least 32'),
    );
  });

  test('several keys for rotation', () async {
    final config = await ServiceConfig.fromEnvironment({
      'VERIFIER_API_KEYS': '$key, ${key}x',
    });
    expect(config.apiKeys, [key, '${key}x']);
  });

  test('decisions and server checks can be set', () async {
    final config = await ServiceConfig.fromEnvironment({
      'VERIFIER_API_KEY': key,
      'DECISION_UNATTESTED': 'reject',
      'DECISION_OUTSIDE_GEOFENCE': 'review',
      'MAX_SPEED_KMH': '150',
      'MAX_SAMPLE_AGE_SECONDS': '120',
    });
    expect(config.policy.unattested, Decision.reject);
    expect(config.policy.outsideGeofence, Decision.review);
    expect(config.serverChecks.maxSpeedKmh, 150);
    expect(config.serverChecks.maxSampleAge, const Duration(minutes: 2));
  });

  test('invalid values are reported by name', () async {
    expect(
      ServiceConfig.fromEnvironment({
        'VERIFIER_API_KEY': key,
        'DECISION_UNATTESTED': 'maybe',
      }),
      throwsConfig('DECISION_UNATTESTED'),
    );
    expect(
      ServiceConfig.fromEnvironment({
        'VERIFIER_API_KEY': key,
        'MAX_SPEED_KMH': 'fast',
      }),
      throwsConfig('MAX_SPEED_KMH'),
    );
  });

  test('half-configured platforms are refused', () async {
    expect(
      ServiceConfig.fromEnvironment({
        'VERIFIER_API_KEY': key,
        'ANDROID_PACKAGE_NAME': 'com.example.app',
      }),
      throwsConfig('service account'),
    );
    expect(
      ServiceConfig.fromEnvironment({
        'VERIFIER_API_KEY': key,
        'APPLE_TEAM_ID': 'ABCDE12345',
      }),
      throwsConfig('APPLE_BUNDLE_ID'),
    );
    expect(
      ServiceConfig.fromEnvironment({
        'VERIFIER_API_KEY': key,
        'APPLE_TEAM_ID': 'ABCDE12345',
        'APPLE_BUNDLE_ID': 'com.example.app',
      }),
      throwsConfig('APPLE_ROOT_CA_FILE'),
    );
    expect(
      ServiceConfig.fromEnvironment({
        'VERIFIER_API_KEY': key,
        'GOOGLE_APPLICATION_CREDENTIALS': '/does/not/exist.json',
      }),
      throwsConfig('does not exist'),
    );
  });

  test('iOS reads the bundled Apple root certificate', () async {
    final config = await ServiceConfig.fromEnvironment({
      'VERIFIER_API_KEY': key,
      'APPLE_TEAM_ID': 'ABCDE12345',
      'APPLE_BUNDLE_ID': 'com.example.app',
      'APPLE_ROOT_CA_FILE': 'certs/Apple_App_Attestation_Root_CA.pem',
    });
    expect(config.ios, isTrue);
    expect(config.appleRootCaPem, contains('BEGIN CERTIFICATE'));
    // The verifier accepts it as a root.
    AppAttestVerifier(
      teamId: config.appleTeamId!,
      bundleId: config.appleBundleId!,
      rootCertificatePem: config.appleRootCaPem!,
    );
    expect(
      File('certs/Apple_App_Attestation_Root_CA.pem').existsSync(),
      isTrue,
    );
  });
}
