# location_integrity_server

[![CI](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml/badge.svg)](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml)

Server-side verification for check-ins from the [`location_integrity`](https://pub.dev/packages/location_integrity) Flutter package.

The Flutter package scores each check-in on the device. This package lets your Dart backend check that a report really came from your app on a genuine device, unaltered and not replayed, and turns it into an **accept / review / reject** decision.

- **Play Integrity (Android):** decodes standard-request tokens with Google's API and checks the request hash, package name, signing certificate, token age, and app and device verdicts.
- **App Attest (iOS):** verifies the one-time key attestation (certificate chain to Apple's root, nonce, key id, app id, environment) and the signed assertion on each check-in (ECDSA signature, app id, increasing counter).
- **Single-use nonces** bound to the user, so captured requests cannot be replayed.
- **Server-side checks the phone cannot fake:** impossible travel between a user's check-ins (even from different devices, which catches someone checking in for a colleague), and fix times compared with the server's own clock.
- **Report sanity checks:** the risk score must equal the sum of the findings' weights, and unknown schema versions are refused.
- **Configurable decision policy** by risk level, geofence result and attestation status.

Pure Dart. It runs on any Dart server (Shelf, Dart Frog, Serverpod, Cloud Run, a plain `dart:io` server).

> **Backend not in Dart?** The [verifier Docker service](https://github.com/muktadirsonyy911/location_integrity/tree/main/services/verifier) runs this package behind a small HTTP API for Node.js, PHP, Python, Java or Go backends.

## Quick start

### 1. Install

```yaml
dependencies:
  location_integrity_server: ^0.1.0
```

### 2. Create the verifier once at startup

```dart
import 'dart:io';
import 'package:location_integrity_server/location_integrity_server.dart';

final verifier = CheckInVerifier(
  nonces: InMemoryNonceStore(),         // use your DB or Redis with several instances
  keys: InMemoryAppAttestKeyStore(),    // use your DB with several instances
  history: InMemoryCheckInHistoryStore(), // optional: impossible travel across check-ins
  playIntegrity: await PlayIntegrityVerifier.fromServiceAccount(
    packageName: 'com.example.app',
    serviceAccountJson: await File('service-account.json').readAsString(),
  ),
  appAttest: AppAttestVerifier(
    teamId: 'ABCDE12345',
    bundleId: 'com.example.app',
    rootCertificatePem: await File('Apple_App_Attestation_Root_CA.pem').readAsString(),
  ),
);
```

Leave out `playIntegrity` or `appAttest` if you only ship one platform.

### 3. Add three endpoints

```dart
// GET /attest/challenge
return {'challenge': await verifier.issueChallenge(subject: userId)};

// POST /attest/register   (iOS sends this once per install)
final reg = await verifier.registerDevice(body, subject: userId);

// POST /checkin           (the app sends checkIn.toJson())
final result = await verifier.verifyCheckIn(body, subject: userId);
switch (result.decision) {
  case Decision.accept: // save the check-in
  case Decision.review: // save it and flag it for a supervisor
  case Decision.reject: // refuse it
}
```

Store `result.report!.json` with the check-in for auditing. Log `result.problems`, but do not send them to the app.

A complete runnable server is in [example/main.dart](example/main.dart).

### Setup values

| Value | Where to get it |
|---|---|
| Service account credentials | Google Cloud console, for the project linked to Play Integrity |
| `certificateSha256Digests` | Play Console → Test and release → App integrity → App signing key certificate (SHA-256) |
| `teamId`, `bundleId` | Apple Developer account and your Xcode target |
| `rootCertificatePem` | [Apple App Attestation Root CA](https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem). Download once and ship it with your server. |

Set `allowDevelopment: true` on `AppAttestVerifier` only while testing development builds.

### Production stores

`InMemoryNonceStore` and `InMemoryAppAttestKeyStore` are for tests and single-instance servers. With several instances, implement `NonceStore` and `AppAttestKeyStore` on shared storage:

- `NonceStore.consume` must be atomic: for example `DELETE ... RETURNING` in SQL, or `GETDEL` in Redis.
- `AppAttestKeyStore.updateCounter` must be compare-and-set: `UPDATE keys SET count = :new WHERE key_id = :id AND count = :expected`.

### Server-side checks

With a `history` store, each check-in is compared with the same user's previous one. Travel faster than `ServerChecks.maxSpeedKmh` (300 km/h by default, after subtracting GPS accuracy) is flagged. Fixes that are more than 10 minutes old, or in the future, by the server's clock are flagged too. Findings appear in `result.serverFindings` and send the check-in to review by default (`DecisionPolicy.serverFinding`). Rejected check-ins are not stored, so they never become the reference point.

```dart
CheckInVerifier(
  ...,
  history: myHistoryStore,                                 // implements CheckInHistoryStore
  serverChecks: const ServerChecks(maxSpeedKmh: 150, maxSampleAge: Duration(hours: 1)),
);
```

### Policy

```dart
CheckInVerifier(
  ...,
  policy: const DecisionPolicy(
    mediumRisk: Decision.accept,          // more lenient
    outsideGeofence: Decision.review,     // treat being outside as a review case
    unattested: Decision.reject,          // refuse devices without attestation
  ),
);
```

Devices without Play Integrity or App Attest cannot attest. The app's `checkIn.toJson()` then sends `{"platform": "none", ...}`, and `verifyCheckIn` decides it with `DecisionPolicy.unattested`, which is `review` by default. Set it to `Decision.reject` if every check-in must be attested.

## What this does not do

- It cannot prove that the GPS fix is real. A genuine phone can run a fake-GPS app. Attestation makes the app's report hard to forge. The report's own signals catch the spoofing.
- It does not exchange the App Attest receipt with Apple for a fraud metric. The receipt is stored in `AppAttestKey.receipt` so you can add that later.
- It does not check Play Integrity's optional `environmentDetails` (such as app access risk). Read them from `result.playIntegrity!.payload` if you need them.

## Testing

The App Attest tests use a certificate chain generated to mirror Apple's (P-384 root and intermediate, P-256 credential certificate with the nonce extension), because real attestations only come from Apple devices. To regenerate it:

```sh
python3 -I tool/gen_app_attest_fixtures.py
```

Before going live, register one real device from a development build and run one check-in end to end.

## License

MIT
