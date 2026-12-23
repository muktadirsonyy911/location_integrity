import 'dart:convert';
import 'dart:io';

import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:location_integrity_verifier/verifier_service.dart';
import 'package:test/test.dart';

void main() {
  late Directory data;

  setUp(() => data = Directory.systemTemp.createTempSync('stores_test'));
  tearDown(() => data.deleteSync(recursive: true));

  group('FileCheckInHistoryStore', () {
    test('keeps the latest check-in per user across instances', () async {
      final record = CheckInRecord(
        latitude: 23.81,
        longitude: 90.41,
        timestamp: DateTime.utc(2026, 1, 1, 9),
        accuracy: 8,
      );
      await FileCheckInHistoryStore(data).save('user/1', record);

      final restored = await FileCheckInHistoryStore(data).latest('user/1');
      expect(restored!.latitude, 23.81);
      expect(restored.timestamp, DateTime.utc(2026, 1, 1, 9));
      expect(restored.accuracy, 8);
      expect(await FileCheckInHistoryStore(data).latest('user-2'), isNull);
    });
  });

  group('FileAppAttestKeyStore', () {
    // The P-256 generator point: a valid public key for storage tests.
    const generator =
        '046B17D1F2E12C4247F8BCE6E563A440F277037D812DEB33A0F4A13945D898C296'
        '4FE342E2FE1A7F9B8EE7EB4A7C0F9E162BCE33576B315ECECBB6406837BF51F5';
    final point = [
      for (var i = 0; i < generator.length; i += 2)
        int.parse(generator.substring(i, i + 2), radix: 16),
    ];

    AppAttestKey key() => AppAttestKey.fromJson({
      'keyId': 'a/b+c==',
      'publicKey': base64.encode(point),
      'signCount': 0,
      'receipt': base64.encode([1, 2, 3]),
      'development': false,
    });

    test('updates the counter only from the expected value', () async {
      final store = FileAppAttestKeyStore(data);
      await store.save(key(), subject: 'user-1');

      expect(
        await store.updateCounter('a/b+c==', expected: 0, newCount: 3),
        isTrue,
      );
      expect(
        await store.updateCounter('a/b+c==', expected: 0, newCount: 4),
        isFalse,
      );
      expect(
        await store.updateCounter('missing', expected: 0, newCount: 1),
        isFalse,
      );

      final restored = await FileAppAttestKeyStore(data).find('a/b+c==');
      expect(restored!.key.signCount, 3);
      expect(restored.subject, 'user-1');
    });

    test('concurrent updates from one counter value succeed once', () async {
      final store = FileAppAttestKeyStore(data);
      await store.save(key());
      final results = await Future.wait([
        for (var i = 1; i <= 10; i++)
          store.updateCounter('a/b+c==', expected: 0, newCount: i),
      ]);
      expect(results.where((r) => r), hasLength(1));
    });
  });
}
