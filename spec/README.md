# Shared specification

Each platform has its own native core: Dart (the reference), Kotlin and Swift. The files here make sure those cores give the same results.

| File | Made by | Checked by |
|---|---|---|
| `test-vectors.json` | Dart reference: `packages/location_integrity/test/spec_vectors_test.dart` | Kotlin `SpecVectorsTest`, Swift `SpecVectorsTests` |
| `native/android-check-ins.json` | Kotlin `ServerFixtureTest` | `packages/location_integrity_server/test/native_fixtures_test.dart` |
| `native/ios-check-ins.json` | Swift `LocationIntegrityTests.testServerFixtures` | the same server test |

`test-vectors.json` contains analyzer scenarios (sample sequences with the expected findings, messages, scores, summaries and geofence results), device-flag cases and geodesy cases. Messages must match character for character. Numbers in messages use Dart's `toStringAsFixed`, which rounds the exact binary value half away from zero.

To change detection behaviour, change the Dart reference first, then regenerate the vectors:

```sh
cd packages/location_integrity
flutter test test/spec_vectors_test.dart --dart-define=UPDATE_VECTORS=true
```

Then update the Kotlin and Swift code until their tests pass again. To regenerate the check-in bodies, run the native tests with `UPDATE_FIXTURES=true`.
