import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1, 9);

  /// Pretends to be Google: the "token" is the request hash the app bound.
  final fakeGoogle = MockClient((request) async {
    final token = (jsonDecode(request.body) as Map)['integrityToken'];
    return http.Response(
      jsonEncode({
        'tokenPayloadExternal': {
          'requestDetails': {
            'requestPackageName': 'dev.example.checkin',
            'requestHash': token,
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

  late TestNonceStore nonces;
  late CheckInVerifier verifier;

  setUp(() {
    nonces = TestNonceStore();
    verifier = CheckInVerifier(
      nonces: nonces,
      keys: InMemoryAppAttestKeyStore(),
      playIntegrity: PlayIntegrityVerifier(
        packageName: 'dev.example.checkin',
        client: fakeGoogle,
        clock: () => now,
      ),
      appAttest: appAttestVerifier(),
      history: InMemoryCheckInHistoryStore(),
      clock: () => now,
    );
  });

  Future<Map<String, Object?>> androidCheckIn(
    Map<String, Object?> report, {
    String subject = 'user-1',
  }) async {
    final nonce = await verifier.issueChallenge(subject: subject);
    final payload = payloadFor(nonce, report);
    return checkInBody(
      platform: 'playIntegrity',
      payload: payload,
      token: hashOf(payload),
    );
  }

  group('Android (Play Integrity)', () {
    test('a clean attested report is accepted', () async {
      final body = await androidCheckIn(reportJson());
      final result = await verifier.verifyCheckIn(body, subject: 'user-1');
      expect(result.decision, Decision.accept);
      expect(result.attested, isTrue);
      expect(result.problems, isEmpty);
      expect(result.report!.sample!.latitude, 23.81);
      expect(result.playIntegrity!.isValid, isTrue);
    });

    test('medium risk is sent for review, high risk is rejected', () async {
      final medium = await androidCheckIn(
        reportJson(
          level: 'medium',
          findings: [
            {'signal': 'speedMismatch', 'weight': 35, 'message': 'moved fast'},
          ],
        ),
      );
      expect(
        (await verifier.verifyCheckIn(medium, subject: 'user-1')).decision,
        Decision.review,
      );

      final high = await androidCheckIn(
        reportJson(
          level: 'high',
          findings: [
            {'signal': 'mockAppActive', 'weight': 55, 'message': 'mock app'},
            {'signal': 'rootedDevice', 'weight': 30, 'message': 'rooted'},
          ],
        ),
      );
      final r = await verifier.verifyCheckIn(high, subject: 'user-1');
      expect(r.decision, Decision.reject);
      expect(r.attested, isTrue);
      expect(r.report!.has('mockAppActive'), isTrue);
    });

    test('a nonce works only once', () async {
      final body = await androidCheckIn(reportJson());
      expect(
        (await verifier.verifyCheckIn(body, subject: 'user-1')).decision,
        Decision.accept,
      );
      final replay = await verifier.verifyCheckIn(body, subject: 'user-1');
      expect(replay.decision, Decision.reject);
      expect(replay.problems.single, contains('Nonce'));
    });

    test("another user's nonce is refused", () async {
      final body = await androidCheckIn(reportJson(), subject: 'user-1');
      final r = await verifier.verifyCheckIn(body, subject: 'user-2');
      expect(r.decision, Decision.reject);
    });

    test('an edited payload no longer matches the attested hash', () async {
      final body = await androidCheckIn(
        reportJson(
          level: 'high',
          findings: [
            {'signal': 'mockAppActive', 'weight': 55, 'message': 'mock app'},
            {'signal': 'rootedDevice', 'weight': 30, 'message': 'rooted'},
          ],
        ),
      );
      // Attacker rewrites the report to look clean, keeping the token.
      final original = body['payload']! as String;
      final decoded = jsonDecode(original) as Map<String, Object?>;
      body['payload'] = payloadFor(decoded['nonce']! as String, reportJson());
      final r = await verifier.verifyCheckIn(body, subject: 'user-1');
      expect(r.decision, Decision.reject);
      expect(r.problems.single, contains('requestHash'));
    });

    test('a recomputed hash with the old token fails at Google', () async {
      final body = await androidCheckIn(
        reportJson(
          level: 'high',
          findings: [
            {'signal': 'mockAppActive', 'weight': 55, 'message': 'mock app'},
          ],
        ),
      );
      final decoded = jsonDecode(body['payload']! as String) as Map;
      final forged = payloadFor(decoded['nonce'] as String, reportJson());
      body['payload'] = forged;
      body['requestHash'] = hashOf(forged); // token still covers the old hash
      final r = await verifier.verifyCheckIn(body, subject: 'user-1');
      expect(r.decision, Decision.reject);
      expect(r.attested, isFalse);
      expect(r.problems.join(), contains('requestHash'));
    });

    test('a hand-assembled report with a lowered score is rejected', () async {
      final body = await androidCheckIn(
        reportJson(
          score: 0,
          findings: [
            {'signal': 'mockAppActive', 'weight': 55, 'message': 'mock app'},
          ],
        ),
      );
      final r = await verifier.verifyCheckIn(body, subject: 'user-1');
      expect(r.decision, Decision.reject);
      expect(r.problems.first, contains('riskScore does not match'));
    });

    test('malformed bodies never throw', () async {
      for (final body in <Map<String, Object?>>[
        {},
        {
          'platform': 'playIntegrity',
          'payload': 'x',
          'requestHash': 'y',
          'token': 'z',
        },
        {
          'platform': 'playIntegrity',
          'payload': '{"nonce":1}',
          'requestHash': 'y',
          'token': 'z',
        },
        {'platform': 'nope', 'payload': 5, 'requestHash': 'y', 'token': 'z'},
      ]) {
        final r = await verifier.verifyCheckIn(body);
        expect(r.decision, Decision.reject, reason: '$body');
      }
    });
  });

  group('iOS (App Attest)', () {
    Future<void> register() async {
      nonces.preload(fx('challenge'), subject: 'user-1');
      final result = await verifier.registerDevice({
        'platform': 'appAttest',
        'keyId': fx('development.keyId'),
        'attestation': fx('development.attestation'),
        'challenge': fx('challenge'),
      }, subject: 'user-1');
      expect(result.accepted, isTrue, reason: result.problem);
    }

    Future<Map<String, Object?>> iosCheckIn(
      int counter, {
      Map<String, Object?>? report,
    }) async {
      final nonce = await verifier.issueChallenge(subject: 'user-1');
      final payload = payloadFor(nonce, report ?? reportJson());
      return checkInBody(
        platform: 'appAttest',
        payload: payload,
        token: signAssertion(payload, counter),
        keyId: fx('development.keyId'),
      );
    }

    test('register once, then attested check-ins are accepted', () async {
      await register();
      final r1 = await verifier.verifyCheckIn(
        await iosCheckIn(1),
        subject: 'user-1',
      );
      expect(r1.decision, Decision.accept, reason: '${r1.problems}');
      expect(r1.attested, isTrue);
      final r2 = await verifier.verifyCheckIn(
        await iosCheckIn(2),
        subject: 'user-1',
      );
      expect(r2.decision, Decision.accept);
    });

    test('registration needs an issued challenge', () async {
      final result = await verifier.registerDevice({
        'platform': 'appAttest',
        'keyId': fx('development.keyId'),
        'attestation': fx('development.attestation'),
        'challenge': fx('challenge'),
      }, subject: 'user-1');
      expect(result.accepted, isFalse);
      expect(result.problem, contains('Challenge'));
    });

    test('a counter that does not increase is refused', () async {
      await register();
      await verifier.verifyCheckIn(await iosCheckIn(5), subject: 'user-1');
      final r = await verifier.verifyCheckIn(
        await iosCheckIn(5),
        subject: 'user-1',
      );
      expect(r.decision, Decision.reject);
      expect(r.problems.single, contains('counter'));
    });

    test('an unregistered key is refused', () async {
      final r = await verifier.verifyCheckIn(
        await iosCheckIn(1),
        subject: 'user-1',
      );
      expect(r.problems.single, contains('Unknown App Attest key'));
    });

    test("a key is bound to the user who registered it", () async {
      await register();
      final nonce = await verifier.issueChallenge(subject: 'user-2');
      final payload = payloadFor(nonce, reportJson());
      final r = await verifier.verifyCheckIn(
        checkInBody(
          platform: 'appAttest',
          payload: payload,
          token: signAssertion(payload, 1),
          keyId: fx('development.keyId'),
        ),
        subject: 'user-2',
      );
      expect(r.problems.single, contains('another user'));
    });
  });

  group('server checks', () {
    Future<CheckInResult> checkInAt(
      double lat,
      double lng,
      DateTime fixTime, {
      DateTime? serverNow,
      String subject = 'user-1',
    }) async {
      final report = reportJson();
      (report['sample']! as Map<String, Object?>)
        ..['lat'] = lat
        ..['lng'] = lng
        ..['timestamp'] = fixTime.toIso8601String();
      verifier = CheckInVerifier(
        nonces: nonces,
        playIntegrity: PlayIntegrityVerifier(
          packageName: 'dev.example.checkin',
          client: fakeGoogle,
          clock: () => now,
        ),
        history: verifier.history,
        clock: () => serverNow ?? fixTime,
      );
      return verifier.verifyCheckIn(
        await androidCheckIn(report, subject: subject),
        subject: subject,
      );
    }

    test('impossible travel between check-ins is sent for review', () async {
      // Dhaka, then Chattogram (~215 km) 20 minutes later, even from a
      // different, clean device: each report alone looks fine.
      final first = await checkInAt(23.8103, 90.4125, now);
      expect(first.decision, Decision.accept);

      final second = await checkInAt(
        22.3569,
        91.7832,
        now.add(const Duration(minutes: 20)),
      );
      expect(second.decision, Decision.review);
      expect(second.serverFindings.single, contains('since the previous'));
      expect(second.problems.first, second.serverFindings.single);
    });

    test('a plausible trip is accepted', () async {
      await checkInAt(23.8103, 90.4125, now);
      // ~215 km in 5 hours.
      final r = await checkInAt(
        22.3569,
        91.7832,
        now.add(const Duration(hours: 5)),
      );
      expect(r.decision, Decision.accept);
      expect(r.serverFindings, isEmpty);
    });

    test('users are tracked separately', () async {
      await checkInAt(23.8103, 90.4125, now, subject: 'user-1');
      final r = await checkInAt(
        22.3569,
        91.7832,
        now.add(const Duration(minutes: 1)),
        subject: 'user-2',
      );
      expect(r.serverFindings, isEmpty);
    });

    test('a fix that is old by server time is flagged', () async {
      final r = await checkInAt(
        23.81,
        90.41,
        now,
        serverNow: now.add(const Duration(hours: 1)),
      );
      expect(r.decision, Decision.review);
      expect(r.serverFindings.single, contains('old by server time'));
    });

    test('a fix from the future by server time is flagged', () async {
      final r = await checkInAt(
        23.81,
        90.41,
        now,
        serverNow: now.subtract(const Duration(minutes: 30)),
      );
      expect(r.serverFindings.single, contains('future'));
    });

    test('rejected check-ins do not become the reference point', () async {
      await checkInAt(23.8103, 90.4125, now);
      // A high-risk report far away is rejected...
      final report = reportJson(
        level: 'high',
        findings: [
          {'signal': 'mockAppActive', 'weight': 60, 'message': 'mock app'},
        ],
      );
      (report['sample']! as Map<String, Object?>)
        ..['lat'] = 22.3569
        ..['lng'] = 91.7832
        ..['timestamp'] = now
            .add(const Duration(minutes: 10))
            .toIso8601String();
      final rejected = await verifier.verifyCheckIn(
        await androidCheckIn(report),
        subject: 'user-1',
      );
      expect(rejected.decision, Decision.reject);
      // ...so a later check-in near Dhaka is still compared with Dhaka.
      final r = await checkInAt(
        23.8110,
        90.4130,
        now.add(const Duration(minutes: 30)),
      );
      expect(r.serverFindings, isEmpty);
    });
  });

  group('policy', () {
    test('unattested reports are at best sent for review', () {
      final r = verifier.verifyUnattested(reportJson());
      expect(r.decision, Decision.review);
      expect(r.attested, isFalse);
    });

    test('CheckIn.toJson() without attestation is sent for review', () async {
      final r = await verifier.verifyCheckIn({
        'platform': 'none',
        'reason': 'unsupported',
        'report': reportJson(),
      });
      expect(r.decision, Decision.review);
      expect(r.attested, isFalse);
      expect(r.problems.first, 'Report is not attested (unsupported)');
      expect(r.report, isNotNull);
    });

    test('unattested high-risk reports are still rejected', () async {
      final r = await verifier.verifyCheckIn({
        'platform': 'none',
        'reason': 'transient',
        'report': reportJson(
          level: 'high',
          findings: [
            {'signal': 'mockAppActive', 'weight': 60, 'message': 'mock app'},
          ],
        ),
      });
      expect(r.decision, Decision.reject);
    });

    test('a strict policy rejects every unattested check-in', () async {
      verifier = CheckInVerifier(
        nonces: nonces,
        policy: const DecisionPolicy(unattested: Decision.reject),
      );
      final r = await verifier.verifyCheckIn({
        'platform': 'none',
        'report': reportJson(),
      });
      expect(r.decision, Decision.reject);
    });

    test('a malformed unattested body is rejected', () async {
      final r = await verifier.verifyCheckIn({'platform': 'none'});
      expect(r.decision, Decision.reject);
    });

    test('outside the geofence can be made a review case', () async {
      verifier = CheckInVerifier(
        nonces: nonces,
        playIntegrity: PlayIntegrityVerifier(
          packageName: 'dev.example.checkin',
          client: fakeGoogle,
          clock: () => now,
        ),
        policy: const DecisionPolicy(outsideGeofence: Decision.review),
      );
      final body = await androidCheckIn(reportJson(insideGeofence: false));
      expect(
        (await verifier.verifyCheckIn(body, subject: 'user-1')).decision,
        Decision.review,
      );
    });

    test('newer report schemas are refused', () async {
      final body = await androidCheckIn({...reportJson(), 'schemaVersion': 2});
      final r = await verifier.verifyCheckIn(body, subject: 'user-1');
      expect(r.decision, Decision.reject);
      expect(r.problems.single, contains('schemaVersion'));
    });
  });
}
