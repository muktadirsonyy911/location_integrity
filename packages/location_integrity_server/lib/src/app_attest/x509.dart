import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'der.dart';

const _oidEcPublicKey = '1.2.840.10045.2.1';
const _oidP256 = '1.2.840.10045.3.1.7';
const _oidP384 = '1.3.132.0.34';
const _oidEcdsaSha256 = '1.2.840.10045.4.3.2';
const _oidEcdsaSha384 = '1.2.840.10045.4.3.3';

/// An EC public key on P-256 or P-384, as an uncompressed point.
class EcPublicKey {
  /// Creates a key from a curve OID and SEC1 point bytes.
  EcPublicKey(this.curveOid, this.point) {
    if (curveOid != _oidP256 && curveOid != _oidP384) {
      throw FormatException('Unsupported EC curve $curveOid');
    }
  }

  /// A P-256 key from its 65-byte uncompressed point.
  factory EcPublicKey.p256(Uint8List point) => EcPublicKey(_oidP256, point);

  /// The named curve's OID.
  final String curveOid;

  /// The SEC1 encoded point (`0x04 ‖ X ‖ Y` for uncompressed).
  final Uint8List point;

  ECDomainParameters get _domain =>
      curveOid == _oidP256 ? ECCurve_prime256v1() : ECCurve_secp384r1();

  /// Verifies an ASN.1 DER ECDSA [signature] over [message], hashing the
  /// message with SHA-256 or SHA-384 first.
  bool verify(Uint8List message, Uint8List signature, {required bool sha384}) {
    try {
      final seq = DerNode.parse(signature);
      if (seq.tag != 0x30 || seq.children.length != 2) return false;
      final r = seq.children[0].unsignedInteger;
      final s = seq.children[1].unsignedInteger;
      final domain = _domain;
      final q = domain.curve.decodePoint(point);
      if (q == null) return false;
      final signer = ECDSASigner(sha384 ? SHA384Digest() : SHA256Digest())
        ..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(q, domain)));
      return signer.verifySignature(message, ECSignature(r, s));
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }
}

/// The parts of an X.509 certificate needed to validate an App Attest chain.
class Certificate {
  Certificate._({
    required this.der,
    required this.tbs,
    required this.signatureAlgorithm,
    required this.signature,
    required this.issuer,
    required this.subject,
    required this.notBefore,
    required this.notAfter,
    required this.publicKey,
    required this.extensions,
  });

  /// Parses a DER certificate.
  factory Certificate.fromDer(Uint8List der) {
    final cert = DerNode.parse(der);
    final top = cert.children;
    if (top.length != 3) throw const FormatException('Malformed certificate');
    final tbsNode = top[0];
    final sigAlg = top[1].children.first.oid;
    final signature = top[2].bitStringBytes;

    var fields = tbsNode.children;
    // Skip the optional [0] EXPLICIT version.
    if (fields.first.tag == 0xa0) fields = fields.sublist(1);
    // serial, signature, issuer, validity, subject, subjectPublicKeyInfo, ...
    final issuer = fields[2].encoded;
    final validity = fields[3].children;
    final subject = fields[4].encoded;
    final spki = fields[5].children;
    final algorithm = spki[0].children;
    if (algorithm[0].oid != _oidEcPublicKey) {
      throw const FormatException('Certificate key is not an EC key');
    }
    final publicKey = EcPublicKey(algorithm[1].oid, spki[1].bitStringBytes);

    final extensions = <String, Uint8List>{};
    for (final field in fields.skip(6)) {
      if (field.tag != 0xa3) continue; // [3] EXPLICIT extensions
      for (final ext in field.children.single.children) {
        final parts = ext.children;
        // extnID, critical (optional BOOLEAN), extnValue (OCTET STRING)
        extensions[parts.first.oid] = parts.last.value;
      }
    }

    return Certificate._(
      der: der,
      tbs: tbsNode.encoded,
      signatureAlgorithm: sigAlg,
      signature: signature,
      issuer: issuer,
      subject: subject,
      notBefore: validity[0].time,
      notAfter: validity[1].time,
      publicKey: publicKey,
      extensions: extensions,
    );
  }

  /// Parses the first certificate in a PEM string.
  factory Certificate.fromPem(String pem) {
    final match = RegExp(
      r'-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----',
    ).firstMatch(pem);
    if (match == null) throw const FormatException('No PEM certificate found');
    final body = match.group(1)!.replaceAll(RegExp(r'\s'), '');
    return Certificate.fromDer(base64.decode(body));
  }

  /// The full DER encoding.
  final Uint8List der;

  /// The DER-encoded TBSCertificate, which the signature covers.
  final Uint8List tbs;

  /// The signature algorithm OID.
  final String signatureAlgorithm;

  /// The DER ECDSA signature.
  final Uint8List signature;

  /// DER-encoded issuer and subject names.
  final Uint8List issuer, subject;

  /// Validity period.
  final DateTime notBefore, notAfter;

  /// The certified public key.
  final EcPublicKey publicKey;

  /// Extension values (the content of extnValue), by OID.
  final Map<String, Uint8List> extensions;

  /// Whether [now] is within the validity period.
  bool isValidAt(DateTime now) =>
      !now.isBefore(notBefore) && !now.isAfter(notAfter);

  /// Whether this certificate was signed by [issuerCert]: the names chain and
  /// the signature verifies with the issuer's key.
  bool isIssuedBy(Certificate issuerCert) {
    if (!_bytesEqual(issuer, issuerCert.subject)) return false;
    final bool sha384;
    if (signatureAlgorithm == _oidEcdsaSha256) {
      sha384 = false;
    } else if (signatureAlgorithm == _oidEcdsaSha384) {
      sha384 = true;
    } else {
      return false;
    }
    return issuerCert.publicKey.verify(tbs, signature, sha384: sha384);
  }
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Constant-time byte comparison.
bool bytesEqual(List<int> a, List<int> b) => _bytesEqual(a, b);
