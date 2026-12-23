// Canonical SHA-256 of spec/test-vectors.json (see canonicalSpecHash).
// The browser test cannot read files, so it checks the vectors it generates against this hash. Updated by
// spec_vectors_test.dart with --dart-define=UPDATE_VECTORS=true.
const specVectorsSha256 =
    'b8ed743a957811e127b2f3fb15417a3739316694bb30cb46d98f02c3a7a70456';
