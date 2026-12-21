import 'dart:convert';
import 'dart:math';

import 'app_attest/app_attest_verifier.dart';

/// Issues and consumes single-use challenges (nonces).
///
/// Implement this on your database or cache (for example Redis with a TTL)
/// for multi-instance servers. [consume] must be atomic: a nonce can succeed
/// only once.
abstract interface class NonceStore {
  /// Issues a fresh random nonce, optionally bound to [subject] (for example
  /// the user id).
  Future<String> issue({String? subject});

  /// Marks [nonce] used. Returns `true` only if it was issued, has not
  /// expired, was bound to the same [subject], and was not used before.
  Future<bool> consume(String nonce, {String? subject});
}

/// A [NonceStore] in memory, for tests and single-instance servers.
class InMemoryNonceStore implements NonceStore {
  /// Creates a store whose nonces expire after [ttl].
  InMemoryNonceStore({
    this.ttl = const Duration(minutes: 5),
    DateTime Function()? clock,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  /// How long a nonce stays valid.
  final Duration ttl;

  final DateTime Function() _clock;
  final Random _random;
  final _issued = <String, ({DateTime expires, String? subject})>{};

  @override
  Future<String> issue({String? subject}) async {
    _purge();
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final nonce = base64Url.encode(bytes).replaceAll('=', '');
    _issued[nonce] = (expires: _clock().add(ttl), subject: subject);
    return nonce;
  }

  @override
  Future<bool> consume(String nonce, {String? subject}) async {
    final entry = _issued.remove(nonce);
    if (entry == null) return false;
    return entry.subject == subject && _clock().isBefore(entry.expires);
  }

  void _purge() {
    final now = _clock();
    _issued.removeWhere((_, e) => !now.isBefore(e.expires));
  }
}

/// Stores verified App Attest keys.
///
/// Implement this on your database. [updateCounter] must be atomic
/// (compare-and-set), so two concurrent requests cannot reuse a counter.
abstract interface class AppAttestKeyStore {
  /// The key for [keyId] and the subject it belongs to, or `null`.
  Future<({AppAttestKey key, String? subject})?> find(String keyId);

  /// Saves a newly registered key for [subject].
  Future<void> save(AppAttestKey key, {String? subject});

  /// Sets the counter to [newCount] only if it is still [expected]. Returns
  /// whether the update happened.
  Future<bool> updateCounter(
    String keyId, {
    required int expected,
    required int newCount,
  });
}

/// An [AppAttestKeyStore] in memory, for tests and single-instance servers.
class InMemoryAppAttestKeyStore implements AppAttestKeyStore {
  final _keys = <String, ({AppAttestKey key, String? subject})>{};

  @override
  Future<({AppAttestKey key, String? subject})?> find(String keyId) async =>
      _keys[keyId];

  @override
  Future<void> save(AppAttestKey key, {String? subject}) async =>
      _keys[key.keyId] = (key: key, subject: subject);

  @override
  Future<bool> updateCounter(
    String keyId, {
    required int expected,
    required int newCount,
  }) async {
    final entry = _keys[keyId];
    if (entry == null || entry.key.signCount != expected) return false;
    entry.key.signCount = newCount;
    return true;
  }
}
