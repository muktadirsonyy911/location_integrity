import 'dart:convert';

import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  Matcher failsWith(String text) => throwsA(
    isA<AppAttestException>().having(
      (e) => e.message,
      'message',
      contains(text),
    ),
  );

  group('attestation (device registration)', () {
    test('a development attestation verifies', () {
      final key = appAttestVerifier().verifyAttestation(
        keyId: fx('development.keyId'),
        attestation: fx('development.attestation'),
        challenge: fx('challenge'),
      );
      expect(key.keyId, fx('development.keyId'));
      expect(key.signCount, 0);
      expect(key.development, isTrue);
      expect(utf8.decode(key.receipt), 'test-receipt');
      expect(key.publicKey.point, hasLength(65));
    });

    test('a production attestation verifies without allowDevelopment', () {
      final key = appAttestVerifier(allowDevelopment: false).verifyAttestation(
        keyId: fx('production.keyId'),
        attestation: fx('production.attestation'),
        challenge: fx('challenge'),
      );
      expect(key.development, isFalse);
    });

    test('development keys are refused unless allowed', () {
      expect(
        () => appAttestVerifier(allowDevelopment: false).verifyAttestation(
          keyId: fx('development.keyId'),
          attestation: fx('development.attestation'),
          challenge: fx('challenge'),
        ),
        failsWith('Development'),
      );
    });

    test('a different challenge is refused', () {
      expect(
        () => appAttestVerifier().verifyAttestation(
          keyId: fx('development.keyId'),
          attestation: fx('development.attestation'),
          challenge: 'some-other-challenge',
        ),
        failsWith('Nonce does not match'),
      );
    });

    test('another app (team id) is refused', () {
      expect(
        () => appAttestVerifier(teamId: 'OTHERTEAM1').verifyAttestation(
          keyId: fx('development.keyId'),
          attestation: fx('development.attestation'),
          challenge: fx('challenge'),
        ),
        failsWith('is not for'),
      );
    });

    test('a chain from an untrusted root is refused', () {
      expect(
        () => appAttestVerifier(rootPem: fx('untrustedRootPem'))
            .verifyAttestation(
              keyId: fx('development.keyId'),
              attestation: fx('development.attestation'),
              challenge: fx('challenge'),
            ),
        failsWith('trusted root'),
      );
    });

    test('a keyId that is not the certified key is refused', () {
      expect(
        () => appAttestVerifier().verifyAttestation(
          keyId: fx('production.keyId'),
          attestation: fx('development.attestation'),
          challenge: fx('challenge'),
        ),
        failsWith('keyId does not match'),
      );
    });

    test('expired certificates are refused', () {
      expect(
        () =>
            appAttestVerifier(
              clock: () => DateTime.now().add(const Duration(days: 3700)),
            ).verifyAttestation(
              keyId: fx('development.keyId'),
              attestation: fx('development.attestation'),
              challenge: fx('challenge'),
            ),
        failsWith('expired'),
      );
    });

    test('tampered bytes never verify', () {
      final bytes = base64.decode(fx('development.attestation'));
      final verifier = appAttestVerifier();
      // Flip one byte at a time across the object; none may verify.
      for (var i = 0; i < bytes.length; i += 97) {
        final copy = [...bytes];
        copy[i] ^= 0x01;
        expect(
          () => verifier.verifyAttestation(
            keyId: fx('development.keyId'),
            attestation: base64.encode(copy),
            challenge: fx('challenge'),
          ),
          throwsA(isA<AppAttestException>()),
          reason: 'byte $i',
        );
      }
    });

    test('garbage input fails cleanly', () {
      expect(
        () => appAttestVerifier().verifyAttestation(
          keyId: '!!',
          attestation: 'AAAA',
          challenge: 'c',
        ),
        throwsA(isA<AppAttestException>()),
      );
    });
  });

  group('assertions (signed check-ins)', () {
    late AppAttestKey key;
    setUp(() {
      key = appAttestVerifier().verifyAttestation(
        keyId: fx('development.keyId'),
        attestation: fx('development.attestation'),
        challenge: fx('challenge'),
      );
    });

    test('valid assertions verify and return the counter', () {
      final verifier = appAttestVerifier();
      final c1 = verifier.verifyAssertion(
        key: key,
        assertion: fx('assertions.0.assertion'),
        clientData: utf8.encode(fx('assertions.0.payload')),
      );
      expect(c1, 1);
      key.signCount = c1;
      final c2 = verifier.verifyAssertion(
        key: key,
        assertion: fx('assertions.1.assertion'),
        clientData: utf8.encode(fx('assertions.1.payload')),
      );
      expect(c2, 2);
    });

    test('a changed payload is refused', () {
      expect(
        () => appAttestVerifier().verifyAssertion(
          key: key,
          assertion: fx('assertions.0.assertion'),
          clientData: utf8.encode('${fx('assertions.0.payload')} '),
        ),
        failsWith('signature is invalid'),
      );
    });

    test('a replayed counter is refused', () {
      key.signCount = 1;
      expect(
        () => appAttestVerifier().verifyAssertion(
          key: key,
          assertion: fx('assertions.0.assertion'),
          clientData: utf8.encode(fx('assertions.0.payload')),
        ),
        failsWith('counter did not increase'),
      );
    });

    test('keys survive a JSON round trip (database storage)', () {
      final restored = AppAttestKey.fromJson(
        jsonDecode(jsonEncode(key.toJson())) as Map<String, Object?>,
      );
      expect(
        appAttestVerifier().verifyAssertion(
          key: restored,
          assertion: fx('assertions.0.assertion'),
          clientData: utf8.encode(fx('assertions.0.payload')),
        ),
        1,
      );
    });

    test('Dart-signed assertions verify (test helper sanity check)', () {
      const payload = '{"nonce":"x","report":{}}';
      expect(
        appAttestVerifier().verifyAssertion(
          key: key,
          assertion: signAssertion(payload, 7),
          clientData: utf8.encode(payload),
        ),
        7,
      );
    });
  });
}
