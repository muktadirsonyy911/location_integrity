import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1, 9);
  const hash = 'abcHASHabc';
  // SHA-256 of a pretend signing cert, as Play Console shows it (hex) and as
  // the verdict carries it (base64url).
  const certHex =
      'AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99';
  final certB64 = base64Url
      .encode([for (final h in certHex.split(':')) int.parse(h, radix: 16)])
      .replaceAll('=', '');

  Map<String, Object?> goodPayload({
    String requestHash = hash,
    DateTime? at,
    String app = 'PLAY_RECOGNIZED',
    List<String> device = const ['MEETS_DEVICE_INTEGRITY'],
    String? cert,
  }) => {
    'requestDetails': {
      'requestPackageName': 'dev.example.checkin',
      'requestHash': requestHash,
      'timestampMillis': '${(at ?? now).millisecondsSinceEpoch}',
    },
    'appIntegrity': {
      'appRecognitionVerdict': app,
      'packageName': 'dev.example.checkin',
      'certificateSha256Digest': [cert ?? certB64],
      'versionCode': '42',
    },
    'deviceIntegrity': {'deviceRecognitionVerdict': device},
    'accountDetails': {'appLicensingVerdict': 'LICENSED'},
  };

  PlayIntegrityVerifier verifier({http.Client? client}) =>
      PlayIntegrityVerifier(
        packageName: 'dev.example.checkin',
        client: client ?? MockClient((_) async => http.Response('', 500)),
        certificateSha256Digests: [certHex],
        clock: () => now,
      );

  test('a good verdict passes', () {
    final v = verifier().evaluate(goodPayload(), expectedRequestHash: hash);
    expect(v.failures, isEmpty);
    expect(v.isValid, isTrue);
    expect(v.appRecognitionVerdict, 'PLAY_RECOGNIZED');
  });

  final cases = <String, (Map<String, Object?>, String)>{
    'wrong request hash': (goodPayload(requestHash: 'other'), 'requestHash'),
    'old token': (
      goodPayload(at: now.subtract(const Duration(minutes: 10))),
      'old',
    ),
    'future token': (
      goodPayload(at: now.add(const Duration(minutes: 10))),
      'future',
    ),
    'unrecognized app': (
      goodPayload(app: 'UNRECOGNIZED_VERSION'),
      'appRecognitionVerdict',
    ),
    'failed device': (goodPayload(device: []), 'Device verdict'),
    'basic integrity only': (
      goodPayload(device: ['MEETS_BASIC_INTEGRITY']),
      'MEETS_DEVICE_INTEGRITY',
    ),
    'repackaged app': (goodPayload(cert: 'someoneElse'), 'certificate'),
  };
  cases.forEach((name, c) {
    test('$name fails', () {
      final v = verifier().evaluate(c.$1, expectedRequestHash: hash);
      expect(v.isValid, isFalse);
      expect(v.failures.join(' '), contains(c.$2));
    });
  });

  test('another package fails', () {
    final v = PlayIntegrityVerifier(
      packageName: 'com.attacker.app',
      client: MockClient((_) async => http.Response('', 500)),
      clock: () => now,
    ).evaluate(goodPayload(), expectedRequestHash: hash);
    expect(v.failures.join(' '), contains('requestPackageName'));
  });

  test('verify calls Google decode API and evaluates the result', () async {
    late http.Request sent;
    final client = MockClient((request) async {
      sent = request;
      return http.Response(
        jsonEncode({'tokenPayloadExternal': goodPayload()}),
        200,
      );
    });
    final v = await verifier(
      client: client,
    ).verify(token: 'TOKEN', expectedRequestHash: hash);
    expect(v.isValid, isTrue);
    expect(
      sent.url.toString(),
      'https://playintegrity.googleapis.com/v1/dev.example.checkin:decodeIntegrityToken',
    );
    expect(jsonDecode(sent.body), {'integrityToken': 'TOKEN'});
  });

  test('decode API errors throw PlayIntegrityException', () async {
    final client = MockClient(
      (_) async => http.Response('{"error":"denied"}', 403),
    );
    await expectLater(
      verifier(client: client).verify(token: 't', expectedRequestHash: hash),
      throwsA(
        isA<PlayIntegrityException>().having(
          (e) => e.statusCode,
          'statusCode',
          403,
        ),
      ),
    );
  });
}
