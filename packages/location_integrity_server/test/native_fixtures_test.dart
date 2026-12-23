// Check-in bodies produced by the native libraries (spec/native/), verified
// here so a format change on either side is caught.
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1, 9);
  final file = File('../../spec/native/android-check-ins.json');

  group(
    'native Android library',
    () {
      late Map<String, Object?> bodies;
      late TestNonceStore nonces;
      late CheckInVerifier verifier;

      setUp(() {
        bodies = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
        nonces = TestNonceStore()
          ..preload('android-nonce-1', subject: 'user-1')
          ..preload('android-nonce-2', subject: 'user-1');
        // The fixture's fake token is "fake-token:<requestHash>"; Google would
        // return the hash the app bound into the real token.
        final google = MockClient((request) async {
          final token =
              (jsonDecode(request.body) as Map)['integrityToken'] as String;
          return http.Response(
            jsonEncode({
              'tokenPayloadExternal': {
                'requestDetails': {
                  'requestPackageName': 'dev.example.checkin',
                  'requestHash': token.substring('fake-token:'.length),
                  'timestampMillis': '${now.millisecondsSinceEpoch}',
                },
                'appIntegrity': {'appRecognitionVerdict': 'PLAY_RECOGNIZED'},
                'deviceIntegrity': {
                  'deviceRecognitionVerdict': ['MEETS_DEVICE_INTEGRITY'],
                },
              },
            }),
            200,
          );
        });
        verifier = CheckInVerifier(
          nonces: nonces,
          playIntegrity: PlayIntegrityVerifier(
            packageName: 'dev.example.checkin',
            client: google,
            clock: () => now,
          ),
          clock: () => now,
        );
      });

      Map<String, Object?> body(String name) =>
          bodies[name]! as Map<String, Object?>;

      test('an attested check-in is accepted', () async {
        final result = await verifier.verifyCheckIn(
          body('attested'),
          subject: 'user-1',
        );
        expect(result.problems, isEmpty);
        expect(result.decision, Decision.accept);
        expect(result.attested, isTrue);
        expect(result.report!.sample!.latitude, 23.8103);
        expect(result.report!.isConsistent, isTrue);
      });

      test('a mocked, attested check-in is rejected on its findings', () async {
        final result = await verifier.verifyCheckIn(
          body('attestedHighRisk'),
          subject: 'user-1',
        );
        expect(result.attested, isTrue);
        expect(result.report!.riskLevel, 'high');
        expect(result.decision, Decision.reject);
      });

      test('an unattested check-in is sent for review', () async {
        final result = await verifier.verifyCheckIn(
          body('unattested'),
          subject: 'user-1',
        );
        expect(result.attested, isFalse);
        expect(result.decision, Decision.review);
        expect(result.problems.first, contains('notConfigured'));
      });

      test('an edited payload is rejected', () async {
        final tampered = Map<String, Object?>.of(body('attested'));
        tampered['payload'] = (tampered['payload']! as String).replaceFirst(
          '23.8103',
          '23.9103',
        );
        final result = await verifier.verifyCheckIn(
          tampered,
          subject: 'user-1',
        );
        expect(result.decision, Decision.reject);
      });
    },
    skip: file.existsSync()
        ? false
        : 'spec/native/android-check-ins.json missing',
  );

  final iosFile = File('../../spec/native/ios-check-ins.json');

  group(
    'native iOS library',
    () {
      late Map<String, Object?> bodies;
      late TestNonceStore nonces;
      late CheckInVerifier verifier;

      Map<String, Object?> body(String name) =>
          bodies[name]! as Map<String, Object?>;

      // The Swift test signs with the development key from
      // test/fixtures/app_attest.json, so register it first.
      setUp(() async {
        bodies = jsonDecode(iosFile.readAsStringSync()) as Map<String, Object?>;
        nonces = TestNonceStore()
          ..preload(fx('challenge'), subject: 'user-1')
          ..preload('ios-nonce-1', subject: 'user-1')
          ..preload('ios-nonce-2', subject: 'user-1');
        verifier = CheckInVerifier(
          nonces: nonces,
          keys: InMemoryAppAttestKeyStore(),
          appAttest: appAttestVerifier(),
          clock: () => now,
        );
        final registration = await verifier.registerDevice(
          body('registration'),
          subject: 'user-1',
        );
        expect(registration.accepted, isTrue, reason: registration.problem);
      });

      test('an attested check-in is accepted', () async {
        final result = await verifier.verifyCheckIn(
          body('attested'),
          subject: 'user-1',
        );
        expect(result.problems, isEmpty);
        expect(result.decision, Decision.accept);
        expect(result.attested, isTrue);
        expect(result.report!.sample!.latitude, 23.8103);
        expect(result.report!.isConsistent, isTrue);
      });

      test('a mocked, attested check-in is rejected on its findings', () async {
        await verifier.verifyCheckIn(body('attested'), subject: 'user-1');
        final result = await verifier.verifyCheckIn(
          body('attestedHighRisk'),
          subject: 'user-1',
        );
        expect(result.attested, isTrue, reason: '${result.problems}');
        expect(result.report!.riskLevel, 'high');
        expect(result.decision, Decision.reject);
      });

      test('an unattested check-in is sent for review', () async {
        final result = await verifier.verifyCheckIn(
          body('unattested'),
          subject: 'user-1',
        );
        expect(result.attested, isFalse);
        expect(result.decision, Decision.review);
        expect(result.problems.first, contains('notConfigured'));
      });

      test('an edited payload is rejected', () async {
        final tampered = Map<String, Object?>.of(body('attested'));
        tampered['payload'] = (tampered['payload']! as String).replaceFirst(
          '23.8103',
          '23.9103',
        );
        final result = await verifier.verifyCheckIn(
          tampered,
          subject: 'user-1',
        );
        expect(result.decision, Decision.reject);
      });
    },
    skip: iosFile.existsSync()
        ? false
        : 'spec/native/ios-check-ins.json missing',
  );
}
