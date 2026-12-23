// The shared vectors, run with JavaScript numbers. Browser tests cannot read
// spec/test-vectors.json, so this compares the canonical hash of the generated text
// with the one spec_vectors_test.dart keeps up to date.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

import 'spec_vectors.dart';
import 'spec_vectors_hash.dart';

void main() {
  test('web build matches spec/test-vectors.json', () {
    final generated = generateSpecVectors();
    final hash = canonicalSpecHash(generated);
    if (hash != specVectorsSha256) {
      // Print it so the difference can be found with a diff.
      // ignore: avoid_print
      print(generated);
    }
    expect(hash, specVectorsSha256);
  });
}
