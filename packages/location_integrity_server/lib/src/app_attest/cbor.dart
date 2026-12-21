import 'dart:convert';
import 'dart:typed_data';

/// Decodes the subset of CBOR used by App Attest: unsigned and negative
/// integers, byte strings, text strings, arrays and maps, with definite
/// lengths. Byte strings decode to [Uint8List], maps to `Map<Object?, Object?>`.
Object? decodeCbor(Uint8List bytes) {
  final reader = _CborReader(bytes);
  final value = reader.read(0);
  if (reader.offset != bytes.length) {
    throw const FormatException('Trailing bytes after CBOR value');
  }
  return value;
}

class _CborReader {
  _CborReader(this.bytes);

  final Uint8List bytes;
  int offset = 0;

  static const _maxDepth = 16;

  Object? read(int depth) {
    if (depth > _maxDepth) throw const FormatException('CBOR nested too deep');
    final initial = _byte();
    final major = initial >> 5;
    final info = initial & 0x1f;
    switch (major) {
      case 0:
        return _argument(info);
      case 1:
        return -1 - _argument(info);
      case 2:
        return _take(_argument(info));
      case 3:
        return utf8.decode(_take(_argument(info)));
      case 4:
        final n = _argument(info);
        return [for (var i = 0; i < n; i++) read(depth + 1)];
      case 5:
        final n = _argument(info);
        final map = <Object?, Object?>{};
        for (var i = 0; i < n; i++) {
          final key = read(depth + 1);
          map[key] = read(depth + 1);
        }
        return map;
      default:
        throw FormatException('Unsupported CBOR major type $major');
    }
  }

  int _argument(int info) {
    if (info < 24) return info;
    final size = switch (info) {
      24 => 1,
      25 => 2,
      26 => 4,
      27 => 8,
      _ => throw const FormatException('Indefinite CBOR lengths unsupported'),
    };
    var value = 0;
    for (final b in _take(size)) {
      value = (value << 8) | b;
    }
    if (value < 0) throw const FormatException('CBOR integer too large');
    return value;
  }

  int _byte() {
    if (offset >= bytes.length) throw const FormatException('Truncated CBOR');
    return bytes[offset++];
  }

  Uint8List _take(int n) {
    if (n < 0 || offset + n > bytes.length) {
      throw const FormatException('Truncated CBOR');
    }
    final out = Uint8List.sublistView(bytes, offset, offset + n);
    offset += n;
    return out;
  }
}
