// Shared test vectors for the native Kotlin and Swift libraries.
//
// The Dart analyzer is the reference implementation. This test runs the
// scenarios in spec_vectors.dart through it and compares the result with
// spec/test-vectors.json, which the Kotlin and Swift test suites also read,
// so every platform must produce exactly the same findings, messages,
// scores and geofence results.
//
// After an intended behaviour change, regenerate the file:
//   flutter test test/spec_vectors_test.dart --dart-define=UPDATE_VECTORS=true
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'spec_vectors.dart';
import 'spec_vectors_hash.dart';

const _update = bool.fromEnvironment('UPDATE_VECTORS');
final _file = File('../../spec/test-vectors.json');
final _hashFile = File('test/spec_vectors_hash.dart');

void main() {
  test('Dart reference matches spec/test-vectors.json', () {
    final generated = generateSpecVectors();
    if (_update || !_file.existsSync()) {
      _file.writeAsStringSync(generated);
      final hash = canonicalSpecHash(generated);
      _hashFile.writeAsStringSync(_hashFile
          .readAsStringSync()
          .replaceFirst(RegExp("'[0-9a-f]{64}'"), "'$hash'"));
      markTestSkipped('Wrote ${_file.path} and ${_hashFile.path}');
      return;
    }
    expect(
      generated,
      _file.readAsStringSync(),
      reason: 'The Dart analyzer no longer matches the shared vectors. If '
          'the change is intended, regenerate them with '
          '--dart-define=UPDATE_VECTORS=true and update Kotlin and Swift.',
    );
  });

  test('the hash the browser test uses is up to date', () {
    expect(
      canonicalSpecHash(_file.readAsStringSync()),
      specVectorsSha256,
      reason: 'Regenerate with --dart-define=UPDATE_VECTORS=true.',
    );
  });
}
