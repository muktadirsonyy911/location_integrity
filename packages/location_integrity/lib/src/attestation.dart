import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'report.dart';

/// Which attestation service produced a token.
enum AttestationPlatform {
  /// Google Play Integrity API (standard requests).
  playIntegrity,

  /// Apple App Attest.
  appAttest,
}

/// Why attestation failed.
enum AttestationErrorCode {
  /// The platform has no supported attestation service (web, desktop, iOS
  /// simulator, or a device without App Attest).
  unsupported,

  /// iOS: no App Attest key yet. Call [ReportAttestor.registerDevice] first.
  notRegistered,

  /// Android: [ReportAttestor] was created without a cloud project number.
  missingCloudProjectNumber,

  /// A temporary problem (network, Play services busy). Retrying later may
  /// succeed.
  transient,

  /// The service refused or failed. See [AttestationException.message].
  failed,
}

/// Thrown when an attestation step fails.
class AttestationException implements Exception {
  /// Creates the exception.
  const AttestationException(this.code, this.message, {this.platformCode});

  /// What kind of failure this is.
  final AttestationErrorCode code;

  /// Explanation for logs.
  final String message;

  /// The native error code, when there is one (for example a Play Integrity
  /// `StandardIntegrityErrorCode`).
  final Object? platformCode;

  @override
  String toString() => 'AttestationException(${code.name}: $message'
      '${platformCode == null ? '' : ', platformCode: $platformCode'})';
}

/// One-time App Attest key registration (iOS), to send to your server.
///
/// The server verifies [attestation] against the challenge it issued, then
/// stores the key's public key and a counter for [keyId]. See
/// `doc/attestation.md`.
@immutable
class DeviceRegistration {
  /// Creates a registration.
  const DeviceRegistration({
    required this.keyId,
    required this.attestation,
    required this.challenge,
  });

  /// The App Attest key identifier (base64).
  final String keyId;

  /// The attestation object from Apple (base64 of the CBOR bytes).
  final String attestation;

  /// The server challenge the attestation is bound to, sent back so the
  /// server can check and consume it.
  final String challenge;

  /// JSON form for your registration endpoint.
  Map<String, Object?> toJson() => {
        'platform': AttestationPlatform.appAttest.name,
        'keyId': keyId,
        'attestation': attestation,
        'challenge': challenge,
      };
}

/// An [IntegrityReport] bound to a platform attestation token.
///
/// Send [toJson] to your server. The server recomputes the hash of
/// [payload], checks it against the token, and checks the nonce it issued.
/// See `doc/attestation.md`.
@immutable
class AttestedReport {
  /// Creates an attested report.
  const AttestedReport({
    required this.payload,
    required this.requestHash,
    required this.platform,
    required this.token,
    this.keyId,
  });

  /// The exact JSON string that was hashed: `{"nonce": ..., "report": ...}`.
  ///
  /// Send it as a string and hash the received bytes on the server. Do not
  /// re-encode it, or the hash will not match.
  final String payload;

  /// `base64url(SHA-256(utf8(payload)))` without padding. This is the Play
  /// Integrity `requestHash`. App Attest uses the raw digest instead.
  final String requestHash;

  /// Which service produced [token].
  final AttestationPlatform platform;

  /// Play Integrity: the encrypted integrity token. App Attest: the
  /// assertion (base64 of the CBOR bytes).
  final String token;

  /// App Attest key identifier, `null` on Android.
  final String? keyId;

  /// JSON form for your check-in endpoint.
  Map<String, Object?> toJson() => {
        'platform': platform.name,
        'payload': payload,
        'requestHash': requestHash,
        'token': token,
        if (keyId != null) 'keyId': keyId,
      };
}

/// Native attestation calls. Implement this to supply a fake in tests.
abstract interface class AttestationBridge {
  /// The service available on this device, or `null` if there is none.
  Future<AttestationPlatform?> supportedPlatform();

  /// Android: warms up the Play Integrity token provider.
  Future<void> preparePlayIntegrity(int cloudProjectNumber);

  /// Android: requests a standard Play Integrity token for [requestHash].
  Future<String> requestPlayIntegrityToken(String requestHash);

  /// iOS: the stored App Attest key id, or `null`.
  Future<String?> storedAppAttestKeyId();

  /// iOS: creates and attests a new key with [clientDataHash], stores its id,
  /// and returns the id and the attestation object.
  Future<({String keyId, Uint8List attestation})> attestNewAppAttestKey(
      Uint8List clientDataHash);

  /// iOS: signs [clientDataHash] with the stored key.
  Future<Uint8List> generateAppAttestAssertion(
      String keyId, Uint8List clientDataHash);

  /// iOS: forgets the stored key id.
  Future<void> clearAppAttestKey();
}

/// Binds [IntegrityReport]s to Play Integrity (Android) or App Attest (iOS)
/// so your server can check that a report came from your genuine app on a
/// genuine device and was not altered or replayed.
///
/// ```dart
/// final attestor = ReportAttestor(cloudProjectNumber: 123456789012);
///
/// // iOS, once per install: register a key with a challenge from your server.
/// if (await attestor.needsRegistration()) {
///   final reg = await attestor.registerDevice(challenge: serverChallenge);
///   await api.registerDevice(reg.toJson());
/// }
///
/// // Each check-in: get a fresh nonce from your server.
/// final attested = await attestor.attest(report, nonce: serverNonce);
/// await api.checkIn(attested.toJson());
/// ```
///
/// Attestation is strong evidence that the app and device are genuine. It
/// does not prove the GPS fix is real: a genuine phone can still run a
/// fake-GPS app. That is what the report's signals are for; attestation makes
/// them much harder to forge.
class ReportAttestor {
  /// Creates an attestor.
  ///
  /// [cloudProjectNumber] is your Google Cloud project number, required on
  /// Android. [bridge] exists for testing.
  ReportAttestor({this.cloudProjectNumber, AttestationBridge? bridge})
      : _bridge = bridge ?? const MethodChannelAttestationBridge();

  /// Google Cloud project number linked to Play Integrity.
  final int? cloudProjectNumber;

  final AttestationBridge _bridge;
  Future<void>? _prepared;

  /// The service available on this device, or `null` if none.
  Future<AttestationPlatform?> supportedPlatform() =>
      _guard(_bridge.supportedPlatform);

  /// Whether [registerDevice] must be called before [attest]. Always `false`
  /// on Android.
  Future<bool> needsRegistration() async {
    final platform = await supportedPlatform();
    if (platform != AttestationPlatform.appAttest) return false;
    return await _guard(_bridge.storedAppAttestKeyId) == null;
  }

  /// Android: prepares the Play Integrity token provider ahead of time so
  /// the first [attest] is fast. Optional; [attest] prepares on demand.
  Future<void> prepare() async {
    if (await supportedPlatform() != AttestationPlatform.playIntegrity) return;
    await _prepare();
  }

  /// iOS: creates and attests a new App Attest key, bound to [challenge],
  /// a one-time random value issued by your server.
  ///
  /// Send the result to your server, which verifies it and stores the key.
  /// Replaces any existing key. If the server rejects it, call [reset] and
  /// try again later.
  Future<DeviceRegistration> registerDevice({required String challenge}) async {
    final platform = await supportedPlatform();
    if (platform != AttestationPlatform.appAttest) {
      throw const AttestationException(AttestationErrorCode.unsupported,
          'Device registration is only needed for App Attest (iOS)');
    }
    final hash =
        Uint8List.fromList(sha256.convert(utf8.encode(challenge)).bytes);
    final result = await _guard(() => _bridge.attestNewAppAttestKey(hash));
    return DeviceRegistration(
      keyId: result.keyId,
      attestation: base64.encode(result.attestation),
      challenge: challenge,
    );
  }

  /// Binds [report] to [nonce] and a platform attestation token.
  ///
  /// [nonce] must be a fresh, single-use random value issued by your server,
  /// so a captured payload cannot be replayed.
  Future<AttestedReport> attest(
    IntegrityReport report, {
    required String nonce,
  }) async {
    if (nonce.isEmpty) {
      throw ArgumentError.value(nonce, 'nonce', 'must not be empty');
    }
    final payload = buildPayload(report, nonce: nonce);
    final digest = sha256.convert(utf8.encode(payload)).bytes;
    final requestHash = base64Url.encode(digest).replaceAll('=', '');

    switch (await supportedPlatform()) {
      case AttestationPlatform.playIntegrity:
        await _prepare();
        String token;
        try {
          token = await _guard(
              () => _bridge.requestPlayIntegrityToken(requestHash));
        } on AttestationException catch (e) {
          // Providers expire; Google recommends preparing again once.
          if (e.platformCode != _providerInvalid) rethrow;
          _prepared = null;
          await _prepare();
          token = await _guard(
              () => _bridge.requestPlayIntegrityToken(requestHash));
        }
        return AttestedReport(
          payload: payload,
          requestHash: requestHash,
          platform: AttestationPlatform.playIntegrity,
          token: token,
        );

      case AttestationPlatform.appAttest:
        final keyId = await _guard(_bridge.storedAppAttestKeyId);
        if (keyId == null) {
          throw const AttestationException(AttestationErrorCode.notRegistered,
              'No App Attest key. Call registerDevice() first.');
        }
        final assertion = await _guard(() => _bridge.generateAppAttestAssertion(
            keyId, Uint8List.fromList(digest)));
        return AttestedReport(
          payload: payload,
          requestHash: requestHash,
          platform: AttestationPlatform.appAttest,
          token: base64.encode(assertion),
          keyId: keyId,
        );

      case null:
        throw const AttestationException(AttestationErrorCode.unsupported,
            'No attestation service on this platform');
    }
  }

  /// iOS: forgets the App Attest key, for example after the server rejected
  /// it. The next [registerDevice] creates a new one.
  Future<void> reset() async {
    _prepared = null;
    if (await supportedPlatform() == AttestationPlatform.appAttest) {
      await _guard(_bridge.clearAppAttestKey);
    }
  }

  /// The exact string that is hashed and attested.
  @visibleForTesting
  static String buildPayload(IntegrityReport report, {required String nonce}) =>
      jsonEncode({'nonce': nonce, 'report': report.toJson()});

  Future<void> _prepare() {
    final project = cloudProjectNumber;
    if (project == null) {
      throw const AttestationException(
          AttestationErrorCode.missingCloudProjectNumber,
          'Pass cloudProjectNumber to ReportAttestor to use Play Integrity');
    }
    return _prepared ??= _guard(() => _bridge.preparePlayIntegrity(project))
        .catchError((Object e) {
      _prepared = null; // allow a retry after a failure
      throw e;
    });
  }

  /// Converts platform errors into [AttestationException]s.
  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on AttestationException {
      rethrow;
    } on MissingPluginException {
      throw const AttestationException(
          AttestationErrorCode.unsupported, 'Attestation plugin not available');
    } on PlatformException catch (e) {
      throw AttestationException(
        _codeFor(e.code),
        e.message ?? e.code,
        platformCode: e.details,
      );
    }
  }

  static AttestationErrorCode _codeFor(String code) => switch (code) {
        'UNSUPPORTED' => AttestationErrorCode.unsupported,
        'TRANSIENT' => AttestationErrorCode.transient,
        'NOT_REGISTERED' => AttestationErrorCode.notRegistered,
        _ => AttestationErrorCode.failed,
      };

  /// `StandardIntegrityErrorCode.INTEGRITY_TOKEN_PROVIDER_INVALID`.
  static const int _providerInvalid = -19;
}

/// The default [AttestationBridge], backed by the plugin's platform channel.
class MethodChannelAttestationBridge implements AttestationBridge {
  /// Creates the bridge.
  const MethodChannelAttestationBridge();

  static const MethodChannel _channel =
      MethodChannel('dev.muktadir/location_integrity');

  @override
  Future<AttestationPlatform?> supportedPlatform() async {
    if (kIsWeb) return null;
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AttestationPlatform.playIntegrity;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ok = await _channel.invokeMethod<bool>('appAttestSupported');
      return ok == true ? AttestationPlatform.appAttest : null;
    }
    return null;
  }

  @override
  Future<void> preparePlayIntegrity(int cloudProjectNumber) =>
      _channel.invokeMethod<void>(
          'preparePlayIntegrity', {'cloudProjectNumber': cloudProjectNumber});

  @override
  Future<String> requestPlayIntegrityToken(String requestHash) async =>
      (await _channel.invokeMethod<String>(
          'requestPlayIntegrityToken', {'requestHash': requestHash}))!;

  @override
  Future<String?> storedAppAttestKeyId() =>
      _channel.invokeMethod<String>('appAttestKeyId');

  @override
  Future<({String keyId, Uint8List attestation})> attestNewAppAttestKey(
      Uint8List clientDataHash) async {
    final r = (await _channel.invokeMapMethod<String, Object?>(
        'appAttestRegister', {'clientDataHash': clientDataHash}))!;
    return (
      keyId: r['keyId']! as String,
      attestation: r['attestation']! as Uint8List,
    );
  }

  @override
  Future<Uint8List> generateAppAttestAssertion(
          String keyId, Uint8List clientDataHash) async =>
      (await _channel.invokeMethod<Uint8List>('appAttestAssert',
          {'keyId': keyId, 'clientDataHash': clientDataHash}))!;

  @override
  Future<void> clearAppAttestKey() =>
      _channel.invokeMethod<void>('appAttestClearKey');
}
