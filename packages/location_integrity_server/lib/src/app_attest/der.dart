import 'dart:typed_data';

/// A minimal DER (ASN.1) reader: enough to walk X.509 certificates and
/// ECDSA signatures. Only definite lengths are supported, as DER requires.
class DerNode {
  DerNode._(this.tag, this.encoded, this.valueOffset);

  /// Parses exactly one DER element from [bytes].
  factory DerNode.parse(Uint8List bytes) {
    final node = _read(bytes, 0);
    if (node.encoded.length != bytes.length) {
      throw const FormatException('Trailing bytes after DER element');
    }
    return node;
  }

  /// The identifier octet, for example `0x30` for SEQUENCE.
  final int tag;

  /// The full element: tag, length and value.
  final Uint8List encoded;

  final int valueOffset;

  /// The value octets.
  Uint8List get value => Uint8List.sublistView(encoded, valueOffset);

  /// Whether the element is constructed (contains other elements).
  bool get isConstructed => tag & 0x20 != 0;

  /// Child elements of a constructed element.
  List<DerNode> get children {
    if (!isConstructed) {
      throw FormatException('DER tag 0x${tag.toRadixString(16)} is primitive');
    }
    final v = value;
    final out = <DerNode>[];
    var offset = 0;
    while (offset < v.length) {
      final child = _read(v, offset);
      out.add(child);
      offset += child.encoded.length;
    }
    return out;
  }

  /// The dotted form of an OBJECT IDENTIFIER.
  String get oid {
    _expect(0x06);
    final v = value;
    if (v.isEmpty) throw const FormatException('Empty OID');
    final parts = <int>[];
    final first = v[0];
    parts
      ..add(first < 80 ? first ~/ 40 : 2)
      ..add(first < 80 ? first % 40 : first - 80);
    var acc = 0;
    for (var i = 1; i < v.length; i++) {
      acc = (acc << 7) | (v[i] & 0x7f);
      if (v[i] & 0x80 == 0) {
        parts.add(acc);
        acc = 0;
      }
    }
    return parts.join('.');
  }

  /// The magnitude of an INTEGER, as an unsigned big integer.
  BigInt get unsignedInteger {
    _expect(0x02);
    var result = BigInt.zero;
    for (final b in value) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  /// The payload of a BIT STRING with no unused bits.
  Uint8List get bitStringBytes {
    _expect(0x03);
    final v = value;
    if (v.isEmpty || v[0] != 0) {
      throw const FormatException('Unsupported BIT STRING padding');
    }
    return Uint8List.sublistView(v, 1);
  }

  /// A UTCTime or GeneralizedTime value.
  DateTime get time {
    final s = String.fromCharCodes(value);
    if (tag == 0x17) {
      // YYMMDDHHMMSSZ
      final yy = int.parse(s.substring(0, 2));
      return DateTime.utc(
        yy >= 50 ? 1900 + yy : 2000 + yy,
        int.parse(s.substring(2, 4)),
        int.parse(s.substring(4, 6)),
        int.parse(s.substring(6, 8)),
        int.parse(s.substring(8, 10)),
        int.parse(s.substring(10, 12)),
      );
    }
    if (tag == 0x18) {
      // YYYYMMDDHHMMSSZ
      return DateTime.utc(
        int.parse(s.substring(0, 4)),
        int.parse(s.substring(4, 6)),
        int.parse(s.substring(6, 8)),
        int.parse(s.substring(8, 10)),
        int.parse(s.substring(10, 12)),
        int.parse(s.substring(12, 14)),
      );
    }
    throw FormatException('DER tag 0x${tag.toRadixString(16)} is not a time');
  }

  void _expect(int expected) {
    if (tag != expected) {
      throw FormatException(
        'Expected DER tag 0x${expected.toRadixString(16)}, '
        'got 0x${tag.toRadixString(16)}',
      );
    }
  }

  static DerNode _read(Uint8List bytes, int start) {
    if (start + 2 > bytes.length) throw const FormatException('Truncated DER');
    final tag = bytes[start];
    if (tag & 0x1f == 0x1f) {
      throw const FormatException('High-tag-number DER is not supported');
    }
    var offset = start + 1;
    var length = bytes[offset++];
    if (length & 0x80 != 0) {
      final count = length & 0x7f;
      if (count == 0 || count > 4) {
        throw const FormatException('Unsupported DER length');
      }
      if (offset + count > bytes.length) {
        throw const FormatException('Truncated DER length');
      }
      length = 0;
      for (var i = 0; i < count; i++) {
        length = (length << 8) | bytes[offset++];
      }
    }
    final end = offset + length;
    if (end > bytes.length) throw const FormatException('Truncated DER value');
    return DerNode._(
      tag,
      Uint8List.sublistView(bytes, start, end),
      offset - start,
    );
  }
}
