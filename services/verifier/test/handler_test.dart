import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:location_integrity_verifier/verifier_service.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// App Attest fixtures from the server package (test CA, not Apple's).
final Map<String, Object?> fixtures =
    jsonDecode(
          File(
            '../../packages/location_integrity_server/test/fixtures/app_attest.json',
          ).readAsStringSync(),
        )
        as Map<String, Object?>;

const apiKey = 'test-key-0123456789abcdef0123456789abcdef';

/// A nonce store that also accepts preloaded values.
class TestNonceStore implements NonceStore {
  final _inner = InMemoryNonceStore();
  final _preloaded = <String, String?>{};

  void preload(String nonce, {String? subject}) => _preloaded[nonce] = subject;

  @override
  Future<String> issue({String? subject}) => _inner.issue(subject: subject);

  @override
  Future<bool> consume(String nonce, {String? subject}) async {
    if (_preloaded.containsKey(nonce)) {
      return _preloaded.remove(nonce) == subject;
    }
    return _inner.consume(nonce, subject: subject);
  }
}

String hashOf(String payload) => base64Url
    .encode(sha256.convert(utf8.encode(payload)).bytes)
    .replaceAll('=', '');

Map<String, Object?> reportJson({
  String level = 'low',
  double lat = 23.81,
  DateTime? at,
}) {
  final time = (at ?? DateTime.now()).toUtc().toIso8601String();
  return {
    'schemaVersion': 1,
    'riskScore': 0,
    'riskLevel': level,
    'trusted': level == 'low',
    'insideGeofence': true,
    'checkedAt': time,
    'sample': {'lat': lat, 'lng': 90.41, 'timestamp': time, 'accuracy': 8},
    'findings': <Object?>[],
    'device': {'available': true, 'isRooted': false},
  };
}

void main() {
  late Directory data;
  late TestNonceStore nonces;
  late Handler handler;
  var googleDown = false;

  /// Pretends to be Google: the "token" is the request hash the app bound.
  final fakeGoogle = MockClient((request) async {
    if (googleDown) return http.Response('unavailable', 503);
    final token = (jsonDecode(request.body) as Map)['integrityToken'];
    return http.Response(
      jsonEncode({
        'tokenPayloadExternal': {
          'requestDetails': {
            'requestPackageName': 'dev.example.checkin',
            'requestHash': token,
            'timestampMillis': '${DateTime.now().millisecondsSinceEpoch}',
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

  CheckInVerifier newVerifier() => CheckInVerifier(
    nonces: nonces,
    keys: FileAppAttestKeyStore(data),
    history: FileCheckInHistoryStore(data),
    playIntegrity: PlayIntegrityVerifier(
      packageName: 'dev.example.checkin',
      client: fakeGoogle,
    ),
    appAttest: AppAttestVerifier(
      teamId: fixtures['teamId']! as String,
      bundleId: fixtures['bundleId']! as String,
      rootCertificatePem: fixtures['rootPem']! as String,
      allowDevelopment: true,
    ),
  );

  setUp(() {
    data = Directory.systemTemp.createTempSync('verifier_test');
    nonces = TestNonceStore();
    googleDown = false;
    handler = buildHandler(
      verifier: newVerifier(),
      apiKeys: [apiKey],
      android: true,
      ios: true,
      log: (_) {},
    );
  });

  tearDown(() => data.deleteSync(recursive: true));

  Future<(int, Map<String, Object?>)> call(
    String method,
    String path, {
    Object? body,
    String? key = apiKey,
  }) async {
    final response = await handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {'authorization': ?(key == null ? null : 'Bearer $key')},
        body: body == null
            ? null
            : body is String
            ? body
            : jsonEncode(body),
      ),
    );
    return (
      response.statusCode,
      jsonDecode(await response.readAsString()) as Map<String, Object?>,
    );
  }

  Future<String> challenge([String subject = 'user-1']) async {
    final (status, json) = await call(
      'POST',
      '/v1/challenge',
      body: {'subject': subject},
    );
    expect(status, 200);
    return json['challenge']! as String;
  }

  Map<String, Object?> androidCheckIn(String nonce, Map<String, Object?> r) {
    final payload = jsonEncode({'nonce': nonce, 'report': r});
    return {
      'platform': 'playIntegrity',
      'payload': payload,
      'requestHash': hashOf(payload),
      'token': hashOf(payload),
    };
  }

  group('access', () {
    test('health needs no key and reports the platforms', () async {
      final (status, json) = await call('GET', '/health', key: null);
      expect(status, 200);
      expect(json, {'status': 'ok', 'android': true, 'ios': true});
    });

    test('a missing or wrong key is refused', () async {
      for (final key in [null, 'wrong', '${apiKey}x']) {
        final (status, _) = await call(
          'POST',
          '/v1/challenge',
          body: {'subject': 'u'},
          key: key,
        );
        expect(status, 401, reason: 'key: $key');
      }
    });

    test('any of several keys is accepted, for key rotation', () async {
      handler = buildHandler(
        verifier: newVerifier(),
        apiKeys: ['old-$apiKey', apiKey],
        log: (_) {},
      );
      final (status, _) = await call(
        'POST',
        '/v1/challenge',
        body: {'subject': 'u'},
        key: 'old-$apiKey',
      );
      expect(status, 200);
    });

    test('unknown routes are 404', () async {
      final (status, _) = await call('GET', '/v1/check-in');
      expect(status, 404);
    });

    test('bad bodies and subjects are 400', () async {
      expect((await call('POST', '/v1/challenge', body: 'not json')).$1, 400);
      expect((await call('POST', '/v1/challenge', body: [1, 2])).$1, 400);
      expect((await call('POST', '/v1/challenge', body: {})).$1, 400);
      expect(
        (await call('POST', '/v1/challenge', body: {'subject': ''})).$1,
        400,
      );
      expect(
        (await call(
          'POST',
          '/v1/check-in',
          body: {'subject': 'u', 'checkIn': 'x'},
        )).$1,
        400,
      );
    });

    test('oversized bodies are refused', () async {
      final big = {'subject': 'u', 'pad': 'x' * (maxBodyBytes + 1)};
      expect((await call('POST', '/v1/challenge', body: big)).$1, 400);
    });
  });

  group('check-in', () {
    test('a clean Android check-in is accepted', () async {
      final nonce = await challenge();
      final (status, json) = await call(
        'POST',
        '/v1/check-in',
        body: {
          'subject': 'user-1',
          'checkIn': androidCheckIn(nonce, reportJson()),
        },
      );
      expect(status, 200);
      expect(json['decision'], 'accept');
      expect(json['attested'], true);
      expect(json['platform'], 'playIntegrity');
      expect(json['problems'], isEmpty);
      expect((json['sample']! as Map)['lat'], 23.81);
      expect((json['report']! as Map)['riskLevel'], 'low');
    });

    test('a replayed check-in is rejected', () async {
      final nonce = await challenge();
      final body = {
        'subject': 'user-1',
        'checkIn': androidCheckIn(nonce, reportJson()),
      };
      expect(
        (await call('POST', '/v1/check-in', body: body)).$2['decision'],
        'accept',
      );
      expect(
        (await call('POST', '/v1/check-in', body: body)).$2['decision'],
        'reject',
      );
    });

    test('a nonce issued to another user is rejected', () async {
      final nonce = await challenge('user-2');
      final (_, json) = await call(
        'POST',
        '/v1/check-in',
        body: {
          'subject': 'user-1',
          'checkIn': androidCheckIn(nonce, reportJson()),
        },
      );
      expect(json['decision'], 'reject');
    });

    test('an unattested check-in is sent for review', () async {
      final (status, json) = await call(
        'POST',
        '/v1/check-in',
        body: {
          'subject': 'user-1',
          'checkIn': {
            'platform': 'none',
            'reason': 'unsupported',
            'report': reportJson(),
          },
        },
      );
      expect(status, 200);
      expect(json['decision'], 'review');
      expect(json['attested'], false);
    });

    test('impossible travel since the last check-in is flagged', () async {
      final now = DateTime.now();
      final first = await challenge();
      await call(
        'POST',
        '/v1/check-in',
        body: {
          'subject': 'user-1',
          'checkIn': androidCheckIn(
            first,
            reportJson(at: now.subtract(const Duration(minutes: 2))),
          ),
        },
      );
      // About 250 km north two minutes later.
      final second = await challenge();
      final (_, json) = await call(
        'POST',
        '/v1/check-in',
        body: {
          'subject': 'user-1',
          'checkIn': androidCheckIn(second, reportJson(lat: 26.06, at: now)),
        },
      );
      expect(json['decision'], 'review');
      expect(json['serverFindings'], isNotEmpty);
    });

    test('Google being down is a 503, not a rejection', () async {
      final nonce = await challenge();
      googleDown = true;
      final (status, _) = await call(
        'POST',
        '/v1/check-in',
        body: {
          'subject': 'user-1',
          'checkIn': androidCheckIn(nonce, reportJson()),
        },
      );
      expect(status, 503);
    });
  });

  group('App Attest registration', () {
    Map<String, Object?> registration() {
      final dev = fixtures['development']! as Map<String, Object?>;
      return {
        'platform': 'appAttest',
        'keyId': dev['keyId'],
        'attestation': dev['attestation'],
        'challenge': fixtures['challenge'],
      };
    }

    test('a valid key is accepted and kept across restarts', () async {
      nonces.preload(fixtures['challenge']! as String, subject: 'user-1');
      final (status, json) = await call(
        'POST',
        '/v1/register',
        body: {'subject': 'user-1', 'registration': registration()},
      );
      expect(status, 200);
      expect(json['accepted'], true, reason: '${json['problem']}');

      // A new store on the same directory, as after a container restart.
      final keyId = (fixtures['development']! as Map)['keyId']! as String;
      final stored = await FileAppAttestKeyStore(data).find(keyId);
      expect(stored, isNotNull);
      expect(stored!.subject, 'user-1');
      expect(stored.key.development, isTrue);
    });

    test('an unknown challenge is refused', () async {
      final (status, json) = await call(
        'POST',
        '/v1/register',
        body: {'subject': 'user-1', 'registration': registration()},
      );
      expect(status, 200);
      expect(json['accepted'], false);
      expect(json['problem'], contains('Challenge'));
    });
  });
}
