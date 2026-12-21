import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:location_integrity_server/src/app_attest/der.dart';
import 'package:pointycastle/export.dart';

/// Fixtures from tool/gen_app_attest_fixtures.py.
final Map<String, Object?> fixtures =
    jsonDecode(File('test/fixtures/app_attest.json').readAsStringSync())
        as Map<String, Object?>;

String fx(String path) {
  Object? node = fixtures;
  for (final part in path.split('.')) {
    node = node is List ? node[int.parse(part)] : (node! as Map)[part];
  }
  return node! as String;
}

AppAttestVerifier appAttestVerifier({
  bool allowDevelopment = true,
  String? teamId,
  String? rootPem,
  DateTime Function()? clock,
}) => AppAttestVerifier(
  teamId: teamId ?? fx('teamId'),
  bundleId: fx('bundleId'),
  rootCertificatePem: rootPem ?? fx('rootPem'),
  allowDevelopment: allowDevelopment,
  clock: clock,
);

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

/// Builds the body an app would send: `AttestedReport.toJson()`.
Map<String, Object?> checkInBody({
  required String platform,
  required String payload,
  required String token,
  String? keyId,
  String? requestHash,
}) => {
  'platform': platform,
  'payload': payload,
  'requestHash': requestHash ?? hashOf(payload),
  'token': token,
  'keyId': ?keyId,
};

String hashOf(String payload) => base64Url
    .encode(sha256.convert(utf8.encode(payload)).bytes)
    .replaceAll('=', '');

/// A report as the Flutter package serializes it.
Map<String, Object?> reportJson({
  String level = 'low',
  List<Map<String, Object?>> findings = const [],
  int? score,
  bool? insideGeofence = true,
}) => {
  'schemaVersion': 1,
  'riskScore':
      score ??
      findings.fold<int>(0, (s, f) => s + (f['weight']! as int)).clamp(0, 100),
  'riskLevel': level,
  'trusted': level == 'low',
  'insideGeofence': ?insideGeofence,
  'checkedAt': '2026-01-01T09:00:00.000Z',
  'sample': {
    'lat': 23.81,
    'lng': 90.41,
    'timestamp': '2026-01-01T09:00:00.000Z',
    'accuracy': 8,
  },
  'findings': findings,
  'device': {'available': true, 'isRooted': false},
};

String payloadFor(String nonce, Map<String, Object?> report) =>
    jsonEncode({'nonce': nonce, 'report': report});

/// Signs [payload] as an App Attest assertion with the fixture's development
/// key, at [counter].
String signAssertion(String payload, int counter, {String? teamId}) {
  final rpIdHash = sha256
      .convert(utf8.encode('${teamId ?? fx('teamId')}.${fx('bundleId')}'))
      .bytes;
  final authData = Uint8List.fromList([
    ...rpIdHash,
    0x40,
    (counter >> 24) & 0xff,
    (counter >> 16) & 0xff,
    (counter >> 8) & 0xff,
    counter & 0xff,
  ]);
  final clientDataHash = sha256.convert(utf8.encode(payload)).bytes;
  final nonce = Uint8List.fromList(
    sha256.convert([...authData, ...clientDataHash]).bytes,
  );

  final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
    ..init(true, PrivateKeyParameter<ECPrivateKey>(_privateKey()));
  final sig = signer.generateSignature(nonce) as ECSignature;
  final der = _derSequence([_derInt(sig.r), _derInt(sig.s)]);

  return base64.encode(
    _cbor({'signature': der, 'authenticatorData': authData}),
  );
}

ECPrivateKey _privateKey() {
  final pem = fx('developmentPrivateKeyPem');
  final body = pem
      .split('\n')
      .where((l) => l.isNotEmpty && !l.startsWith('-----'))
      .join();
  // SEC1: SEQUENCE { version, OCTET STRING privateKey, ... }
  final seq = DerNode.parse(base64.decode(body));
  var d = BigInt.zero;
  for (final b in seq.children[1].value) {
    d = (d << 8) | BigInt.from(b);
  }
  return ECPrivateKey(d, ECCurve_prime256v1());
}

List<int> _derInt(BigInt v) {
  var bytes = <int>[];
  var x = v;
  while (x > BigInt.zero) {
    bytes.insert(0, (x & BigInt.from(0xff)).toInt());
    x >>= 8;
  }
  if (bytes.isEmpty || bytes.first & 0x80 != 0) bytes = [0, ...bytes];
  return [0x02, bytes.length, ...bytes];
}

List<int> _derSequence(List<List<int>> items) {
  final content = items.expand((e) => e).toList();
  return [0x30, content.length, ...content];
}

Uint8List _cbor(Map<String, List<int>> map) {
  List<int> head(int major, int n) => n < 24
      ? [major << 5 | n]
      : n < 256
      ? [major << 5 | 24, n]
      : [major << 5 | 25, n >> 8, n & 0xff];
  final out = <int>[...head(5, map.length)];
  map.forEach((k, v) {
    final key = utf8.encode(k);
    out
      ..addAll(head(3, key.length))
      ..addAll(key)
      ..addAll(head(2, v.length))
      ..addAll(v);
  });
  return Uint8List.fromList(out);
}
