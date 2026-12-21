import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';

class FakeBridge implements AttestationBridge {
  FakeBridge(this.platform);

  AttestationPlatform? platform;
  String? keyId;
  int prepareCalls = 0;
  final requestedHashes = <String>[];
  final assertedHashes = <Uint8List>[];
  Uint8List? registeredHash;

  /// Errors thrown by the next token requests, in order.
  final tokenErrors = <Object>[];

  @override
  Future<AttestationPlatform?> supportedPlatform() async => platform;

  @override
  Future<void> preparePlayIntegrity(int cloudProjectNumber) async =>
      prepareCalls++;

  @override
  Future<String> requestPlayIntegrityToken(String requestHash) async {
    if (tokenErrors.isNotEmpty) throw tokenErrors.removeAt(0);
    requestedHashes.add(requestHash);
    return 'play-token';
  }

  @override
  Future<String?> storedAppAttestKeyId() async => keyId;

  @override
  Future<({String keyId, Uint8List attestation})> attestNewAppAttestKey(
      Uint8List clientDataHash) async {
    registeredHash = clientDataHash;
    keyId = 'key-1';
    return (keyId: 'key-1', attestation: Uint8List.fromList([1, 2, 3]));
  }

  @override
  Future<Uint8List> generateAppAttestAssertion(
      String keyId, Uint8List clientDataHash) async {
    assertedHashes.add(clientDataHash);
    return Uint8List.fromList([9, 9]);
  }

  @override
  Future<void> clearAppAttestKey() async => keyId = null;
}

void main() {
  final report = IntegrityReport.fromFindings(
    const [],
    sample: LocationSample(
      latitude: 23.81,
      longitude: 90.41,
      timestamp: DateTime.utc(2026, 1, 1, 9),
    ),
    checkedAt: DateTime.utc(2026, 1, 1, 9),
  );

  String expectedHash(String payload) => base64Url
      .encode(sha256.convert(utf8.encode(payload)).bytes)
      .replaceAll('=', '');

  test('payload embeds the nonce and the report JSON', () {
    final payload = ReportAttestor.buildPayload(report, nonce: 'n-1');
    final decoded = jsonDecode(payload) as Map<String, Object?>;
    expect(decoded['nonce'], 'n-1');
    expect(decoded['report'], jsonDecode(jsonEncode(report.toJson())));
  });

  group('Play Integrity (Android)', () {
    test('token is bound to the payload hash', () async {
      final bridge = FakeBridge(AttestationPlatform.playIntegrity);
      final attestor = ReportAttestor(cloudProjectNumber: 42, bridge: bridge);

      final attested = await attestor.attest(report, nonce: 'n-1');

      expect(attested.platform, AttestationPlatform.playIntegrity);
      expect(attested.token, 'play-token');
      expect(attested.requestHash, expectedHash(attested.payload));
      expect(attested.requestHash, hasLength(43)); // 32 bytes, no padding
      expect(bridge.requestedHashes, [attested.requestHash]);
      expect(attested.toJson(), isNot(contains('keyId')));
    });

    test('the provider is prepared once and reused', () async {
      final bridge = FakeBridge(AttestationPlatform.playIntegrity);
      final attestor = ReportAttestor(cloudProjectNumber: 42, bridge: bridge);
      await attestor.prepare();
      await attestor.attest(report, nonce: 'a');
      await attestor.attest(report, nonce: 'b');
      expect(bridge.prepareCalls, 1);
      expect(bridge.requestedHashes.toSet(), hasLength(2));
    });

    test('an expired provider is prepared again and retried once', () async {
      final bridge = FakeBridge(AttestationPlatform.playIntegrity)
        ..tokenErrors.add(PlatformException(
            code: 'FAILED', message: 'provider invalid', details: -19));
      final attestor = ReportAttestor(cloudProjectNumber: 42, bridge: bridge);

      final attested = await attestor.attest(report, nonce: 'n');
      expect(attested.token, 'play-token');
      expect(bridge.prepareCalls, 2);
    });

    test('transient errors are classified', () async {
      final bridge = FakeBridge(AttestationPlatform.playIntegrity)
        ..tokenErrors.add(PlatformException(
            code: 'TRANSIENT', message: 'network', details: -3));
      final attestor = ReportAttestor(cloudProjectNumber: 42, bridge: bridge);
      await expectLater(
        attestor.attest(report, nonce: 'n'),
        throwsA(isA<AttestationException>()
            .having((e) => e.code, 'code', AttestationErrorCode.transient)
            .having((e) => e.platformCode, 'platformCode', -3)),
      );
    });

    test('a cloud project number is required', () async {
      final attestor =
          ReportAttestor(bridge: FakeBridge(AttestationPlatform.playIntegrity));
      await expectLater(
        attestor.attest(report, nonce: 'n'),
        throwsA(isA<AttestationException>().having((e) => e.code, 'code',
            AttestationErrorCode.missingCloudProjectNumber)),
      );
    });

    test('no registration is needed', () async {
      final attestor = ReportAttestor(
          cloudProjectNumber: 1,
          bridge: FakeBridge(AttestationPlatform.playIntegrity));
      expect(await attestor.needsRegistration(), isFalse);
      await expectLater(attestor.registerDevice(challenge: 'c'),
          throwsA(isA<AttestationException>()));
    });
  });

  group('App Attest (iOS)', () {
    test('registration attests a key bound to the challenge hash', () async {
      final bridge = FakeBridge(AttestationPlatform.appAttest);
      final attestor = ReportAttestor(bridge: bridge);
      expect(await attestor.needsRegistration(), isTrue);

      final reg = await attestor.registerDevice(challenge: 'challenge-1');

      expect(reg.keyId, 'key-1');
      expect(reg.attestation, base64.encode([1, 2, 3]));
      expect(bridge.registeredHash,
          sha256.convert(utf8.encode('challenge-1')).bytes);
      expect(reg.toJson()['platform'], 'appAttest');
      expect(reg.toJson()['challenge'], 'challenge-1');
      expect(await attestor.needsRegistration(), isFalse);
    });

    test('attest signs the raw SHA-256 of the payload', () async {
      final bridge = FakeBridge(AttestationPlatform.appAttest)..keyId = 'key-1';
      final attestor = ReportAttestor(bridge: bridge);

      final attested = await attestor.attest(report, nonce: 'n-1');

      expect(attested.platform, AttestationPlatform.appAttest);
      expect(attested.keyId, 'key-1');
      expect(attested.token, base64.encode([9, 9]));
      expect(bridge.assertedHashes.single,
          sha256.convert(utf8.encode(attested.payload)).bytes);
      expect(attested.requestHash, expectedHash(attested.payload));
    });

    test('attest without a key asks for registration', () async {
      final attestor =
          ReportAttestor(bridge: FakeBridge(AttestationPlatform.appAttest));
      await expectLater(
        attestor.attest(report, nonce: 'n'),
        throwsA(isA<AttestationException>()
            .having((e) => e.code, 'code', AttestationErrorCode.notRegistered)),
      );
    });

    test('reset forgets the key', () async {
      final bridge = FakeBridge(AttestationPlatform.appAttest)..keyId = 'k';
      final attestor = ReportAttestor(bridge: bridge);
      await attestor.reset();
      expect(await attestor.needsRegistration(), isTrue);
    });
  });

  test('unsupported platforms fail clearly', () async {
    final attestor = ReportAttestor(bridge: FakeBridge(null));
    expect(await attestor.supportedPlatform(), isNull);
    await expectLater(
      attestor.attest(report, nonce: 'n'),
      throwsA(isA<AttestationException>()
          .having((e) => e.code, 'code', AttestationErrorCode.unsupported)),
    );
  });

  test('an empty nonce is rejected', () async {
    final attestor = ReportAttestor(
        cloudProjectNumber: 1,
        bridge: FakeBridge(AttestationPlatform.playIntegrity));
    await expectLater(
        attestor.attest(report, nonce: ''), throwsA(isA<ArgumentError>()));
  });
}
