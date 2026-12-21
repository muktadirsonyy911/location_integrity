import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'cbor.dart';
import 'der.dart';
import 'x509.dart';

const _oidAppAttestNonce = '1.2.840.113635.100.8.2';
final _aaguidDevelopment = ascii.encode('appattestdevelop');
final _aaguidProduction = [...ascii.encode('appattest'), 0, 0, 0, 0, 0, 0, 0];

/// Why App Attest verification failed.
class AppAttestException implements Exception {
  /// Creates the exception.
  const AppAttestException(this.message);

  /// What failed, for logs. Do not return it to clients verbatim.
  final String message;

  @override
  String toString() => 'AppAttestException: $message';
}

/// A verified App Attest key, to store after registration.
class AppAttestKey {
  /// Creates a key record.
  AppAttestKey({
    required this.keyId,
    required this.publicKey,
    required this.signCount,
    required this.receipt,
    required this.development,
  });

  /// Restores a record written by [toJson].
  factory AppAttestKey.fromJson(Map<String, Object?> json) => AppAttestKey(
    keyId: json['keyId']! as String,
    publicKey: EcPublicKey.p256(base64.decode(json['publicKey']! as String)),
    signCount: json['signCount']! as int,
    receipt: base64.decode(json['receipt']! as String),
    development: json['development']! as bool,
  );

  /// The key identifier (base64), as sent by the app.
  final String keyId;

  /// The key's P-256 public key.
  final EcPublicKey publicKey;

  /// The highest counter seen. Each assertion must exceed it.
  int signCount;

  /// Apple's receipt, which can be exchanged for a fraud metric.
  final Uint8List receipt;

  /// Whether the key came from the development environment.
  final bool development;

  /// JSON form for your database.
  Map<String, Object?> toJson() => {
    'keyId': keyId,
    'publicKey': base64.encode(publicKey.point),
    'signCount': signCount,
    'receipt': base64.encode(receipt),
    'development': development,
  };
}

/// Verifies App Attest attestations (device registration) and assertions
/// (each signed request), following Apple's "Validating apps that connect to
/// your server".
class AppAttestVerifier {
  /// Creates a verifier.
  ///
  /// [rootCertificatePem] is Apple's App Attestation Root CA, from
  /// https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem.
  /// Set [allowDevelopment] to accept keys from development builds.
  AppAttestVerifier({
    required String teamId,
    required String bundleId,
    required String rootCertificatePem,
    this.allowDevelopment = false,
    DateTime Function()? clock,
  }) : appId = '$teamId.$bundleId',
       _rpIdHash = Uint8List.fromList(
         sha256.convert(utf8.encode('$teamId.$bundleId')).bytes,
       ),
       _root = Certificate.fromPem(rootCertificatePem),
       _clock = clock ?? DateTime.now;

  /// `TEAMID.bundle.id`.
  final String appId;

  /// Whether development-environment keys are accepted.
  final bool allowDevelopment;

  final Uint8List _rpIdHash;
  final Certificate _root;
  final DateTime Function() _clock;

  /// Verifies a registration and returns the key to store.
  ///
  /// [keyId] and [attestation] are base64 strings from the app's
  /// `DeviceRegistration`; [challenge] is the value you issued for it.
  AppAttestKey verifyAttestation({
    required String keyId,
    required String attestation,
    required String challenge,
  }) => _guard(() => _verifyAttestation(keyId, attestation, challenge));

  AppAttestKey _verifyAttestation(
    String keyId,
    String attestation,
    String challenge,
  ) {
    final keyIdBytes = _b64(keyId, 'keyId');
    final obj = _map(
      decodeCbor(_b64(attestation, 'attestation')),
      'attestation',
    );

    if (obj['fmt'] != 'apple-appattest') {
      throw const AppAttestException(
        'Attestation format is not apple-appattest',
      );
    }
    final attStmt = _map(obj['attStmt'], 'attStmt');
    final authData = _bytes(obj['authData'], 'authData');
    final x5c = attStmt['x5c'];
    if (x5c is! List || x5c.length < 2) {
      throw const AppAttestException(
        'Attestation certificate chain is missing',
      );
    }
    final receipt = _bytes(attStmt['receipt'], 'receipt');

    // 1. Certificate chain: credential cert → intermediate → Apple root.
    final List<Certificate> chain;
    try {
      chain = [for (final c in x5c) Certificate.fromDer(_bytes(c, 'x5c'))];
    } on FormatException catch (e) {
      throw AppAttestException('Malformed certificate: ${e.message}');
    }
    final now = _clock().toUtc();
    for (var i = 0; i < chain.length; i++) {
      if (!chain[i].isValidAt(now)) {
        throw AppAttestException('Certificate $i is expired or not yet valid');
      }
      final issuer = i + 1 < chain.length ? chain[i + 1] : _root;
      if (!chain[i].isIssuedBy(issuer)) {
        throw AppAttestException(
          i + 1 < chain.length
              ? 'Certificate $i is not signed by certificate ${i + 1}'
              : 'Certificate chain does not lead to the trusted root',
        );
      }
    }
    if (!_root.isValidAt(now)) {
      throw const AppAttestException('Root certificate is expired');
    }
    final credCert = chain.first;

    // 2–4. The nonce in the credential certificate binds it to authData and
    // to our challenge.
    final clientDataHash = sha256.convert(utf8.encode(challenge)).bytes;
    final nonce = sha256.convert([...authData, ...clientDataHash]).bytes;
    final ext = credCert.extensions[_oidAppAttestNonce];
    if (ext == null) {
      throw const AppAttestException('Credential certificate has no nonce');
    }
    if (!bytesEqual(_nonceFromExtension(ext), nonce)) {
      throw const AppAttestException('Nonce does not match the challenge');
    }

    // 5. The key id is the SHA-256 of the credential public key.
    final keyHash = sha256.convert(credCert.publicKey.point).bytes;
    if (!bytesEqual(keyHash, keyIdBytes)) {
      throw const AppAttestException('keyId does not match the certified key');
    }

    // 6–9. Authenticator data.
    final parsed = _AuthData.parse(authData, attested: true);
    if (!bytesEqual(parsed.rpIdHash, _rpIdHash)) {
      throw AppAttestException('Attestation is not for $appId');
    }
    if (parsed.signCount != 0) {
      throw const AppAttestException('Attestation counter is not zero');
    }
    final bool development;
    if (bytesEqual(parsed.aaguid!, _aaguidProduction)) {
      development = false;
    } else if (bytesEqual(parsed.aaguid!, _aaguidDevelopment)) {
      if (!allowDevelopment) {
        throw const AppAttestException(
          'Development App Attest keys are not accepted',
        );
      }
      development = true;
    } else {
      throw const AppAttestException('Unknown App Attest environment');
    }
    if (!bytesEqual(parsed.credentialId!, keyIdBytes)) {
      throw const AppAttestException('Credential id does not match keyId');
    }

    return AppAttestKey(
      keyId: keyId,
      publicKey: credCert.publicKey,
      signCount: 0,
      receipt: receipt,
      development: development,
    );
  }

  /// Verifies an assertion over [clientData] (the exact bytes the app hashed,
  /// such as the UTF-8 payload) and returns the new counter.
  ///
  /// On success, store the returned counter as [AppAttestKey.signCount]
  /// before accepting the request, so replays fail.
  int verifyAssertion({
    required AppAttestKey key,
    required String assertion,
    required List<int> clientData,
  }) => _guard(() => _verifyAssertion(key, assertion, clientData));

  int _verifyAssertion(
    AppAttestKey key,
    String assertion,
    List<int> clientData,
  ) {
    final obj = _map(decodeCbor(_b64(assertion, 'assertion')), 'assertion');
    final signature = _bytes(obj['signature'], 'signature');
    final authData = _bytes(obj['authenticatorData'], 'authenticatorData');

    final clientDataHash = sha256.convert(clientData).bytes;
    final nonce = Uint8List.fromList(
      sha256.convert([...authData, ...clientDataHash]).bytes,
    );
    if (!key.publicKey.verify(nonce, signature, sha384: false)) {
      throw const AppAttestException('Assertion signature is invalid');
    }

    final parsed = _AuthData.parse(authData, attested: false);
    if (!bytesEqual(parsed.rpIdHash, _rpIdHash)) {
      throw AppAttestException('Assertion is not for $appId');
    }
    if (parsed.signCount <= key.signCount) {
      throw const AppAttestException(
        'Assertion counter did not increase (possible replay)',
      );
    }
    return parsed.signCount;
  }

  /// Input comes from untrusted clients: any parsing failure (malformed
  /// CBOR, DER, UTF-8, truncated data) must surface as [AppAttestException].
  static T _guard<T>(T Function() body) {
    try {
      return body();
    } on AppAttestException {
      rethrow;
    } on Object catch (e) {
      throw AppAttestException('Malformed input: $e');
    }
  }

  /// extnValue is `SEQUENCE { [1] EXPLICIT OCTET STRING nonce }`.
  static Uint8List _nonceFromExtension(Uint8List ext) {
    try {
      final seq = DerNode.parse(ext);
      final tagged = seq.children.firstWhere((n) => n.tag == 0xa1);
      final octets = tagged.children.single;
      if (octets.tag != 0x04) throw const FormatException('not OCTET STRING');
      return octets.value;
    } on Object {
      throw const AppAttestException('Malformed nonce extension');
    }
  }

  static Uint8List _b64(String value, String name) {
    try {
      return base64.decode(base64.normalize(value));
    } on FormatException {
      throw AppAttestException('$name is not valid base64');
    }
  }

  static Map<Object?, Object?> _map(Object? value, String name) {
    if (value is Map<Object?, Object?>) return value;
    throw AppAttestException('$name is not a CBOR map');
  }

  static Uint8List _bytes(Object? value, String name) {
    if (value is Uint8List) return value;
    throw AppAttestException('$name is missing or not bytes');
  }
}

/// WebAuthn-style authenticator data.
class _AuthData {
  _AuthData(this.rpIdHash, this.signCount, this.aaguid, this.credentialId);

  factory _AuthData.parse(Uint8List data, {required bool attested}) {
    if (data.length < 37) {
      throw const AppAttestException('Authenticator data is too short');
    }
    final rpIdHash = Uint8List.sublistView(data, 0, 32);
    final signCount = ByteData.sublistView(data, 33, 37).getUint32(0);
    if (!attested) return _AuthData(rpIdHash, signCount, null, null);

    if (data.length < 55) {
      throw const AppAttestException('Attested credential data is missing');
    }
    final aaguid = Uint8List.sublistView(data, 37, 53);
    final idLength = ByteData.sublistView(data, 53, 55).getUint16(0);
    if (data.length < 55 + idLength) {
      throw const AppAttestException('Credential id is truncated');
    }
    final credentialId = Uint8List.sublistView(data, 55, 55 + idLength);
    return _AuthData(rpIdHash, signCount, aaguid, credentialId);
  }

  final Uint8List rpIdHash;
  final int signCount;
  final Uint8List? aaguid;
  final Uint8List? credentialId;
}
