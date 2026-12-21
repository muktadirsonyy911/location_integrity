# Location attestation: server verification guide

`ReportAttestor` binds each `IntegrityReport` to a platform attestation token: **Play Integrity** on Android, **App Attest** on iOS. Your server verifies the token and gets three guarantees:

1. **Genuine app:** the report was produced by your unmodified app, not a repackaged copy or a script calling your API.
2. **Genuine device:** on Android, the device passes Play's device integrity check. On iOS, the key lives in the Secure Enclave of a real Apple device.
3. **Unaltered and fresh:** the token covers a hash of the exact report, so it cannot be edited, and it covers a single-use nonce from your server, so it cannot be replayed.

Attestation does **not** prove the GPS fix is real. A genuine, unrooted phone can still run a fake-GPS app. That is what the report's signals are for. Attestation makes those signals much more trustworthy: forging a clean report now requires tampering with your app inside a device that still passes Google's or Apple's checks, instead of simply calling your API with made-up data.

> **Using a Dart backend?** The [`location_integrity_server`](https://pub.dev/packages/location_integrity_server) package implements everything in this guide: nonces, Play Integrity and App Attest verification, and the decision policy. The rest of this document is the specification, for other backends or for review.

## One-time setup

### Android (Play Integrity)

1. In Play Console, open **Test and release → App integrity** and link a Google Cloud project.
2. Enable the **Play Integrity API** in that Cloud project.
3. Create a service account for your server that can call the Play Integrity API.
4. Pass the Cloud **project number** (not the project ID) to the app:

   ```dart
   final attestor = ReportAttestor(cloudProjectNumber: 123456789012);
   ```

### iOS (App Attest)

1. In Xcode, add the **App Attest** capability to the Runner target. This adds the `com.apple.developer.devicecheck.appattest-environment` entitlement. Use `development` while testing and `production` for release builds.
2. Your server needs your **Team ID** and **bundle ID**. The App ID is `TEAMID.bundle.id`.
3. Download Apple's App Attestation root certificate to the server: <https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem>.

App Attest does not work in the iOS simulator. `supportedPlatform()` returns `null` there.

## Protocol

```
App                                         Your server
 │  GET /attest/challenge ───────────────────▶ random 32-byte value, single use, 5 min TTL
 │◀────────────────────────────── {challenge}
 │
 │  (iOS, once per install)
 │  registerDevice(challenge)
 │  POST /attest/register {platform, keyId, attestation, challenge} ─▶ verify (§ iOS registration), store key
 │
 │  (each check-in)
 │  GET /attest/challenge ───────────────────▶ fresh nonce
 │  report = integrity.verify(sample)
 │  attested = attestor.attest(report, nonce)
 │  POST /checkin {platform, payload, requestHash, token, keyId?} ─▶ verify (§ Check-in)
```

Client code: `LocationIntegrity.checkIn` runs this whole protocol. You provide the two network calls:

```dart
final integrity = LocationIntegrity(
  attestation: AttestationOptions(
    cloudProjectNumber: 123456789012,
    getChallenge: () => api.getChallenge(),
    registerDevice: (body) => api.registerDevice(body),
  ),
);

final checkIn = await integrity.checkIn(sample, geofence: outlet);
await api.checkIn(checkIn.toJson());
```

When the device cannot attest, `checkIn.toJson()` is `{"platform": "none", "reason": "<code>", "report": {...}}`. Treat it according to your policy: for example, accept it for review, or reject it. It carries no nonce, so it gives no replay protection.

For full control, use `ReportAttestor` directly (`needsRegistration`, `registerDevice`, `attest`).

## What gets hashed

```
payload     = '{"nonce":"<nonce>","report":{...report.toJson()...}}'   (a JSON string)
digest      = SHA-256(UTF-8 bytes of payload)
requestHash = base64url(digest) without '=' padding                   (43 characters)
```

- **Play Integrity** receives `requestHash` as the request hash.
- **App Attest** receives the raw 32-byte `digest` as `clientDataHash`.

The server must hash the **payload string exactly as received**. Do not parse and re-serialize it before hashing.

## Check-in: steps for both platforms

1. Parse `payload` as JSON. Read `nonce` and `report`.
2. Check that `nonce` was issued by you to this user, has not expired, and has not been used. Mark it used **before** continuing, so that a failed verification still consumes it.
3. Compute `SHA-256(UTF-8 bytes of payload)`. Check that its unpadded base64url form equals `requestHash`.
4. Verify the token with the platform-specific steps below.
5. Apply your policy (see [Decision policy](#decision-policy)).

## Android: Play Integrity token

Decode the token server-side with Google's API:

```
POST https://playintegrity.googleapis.com/v1/<packageName>:decodeIntegrityToken
Authorization: Bearer <service-account access token>
{"integrityToken": "<token>"}
```

In the returned `tokenPayloadExternal`, check:

| Field | Expected |
|---|---|
| `requestDetails.requestPackageName` | Your package name |
| `requestDetails.requestHash` | The `requestHash` you computed in step 3 |
| `requestDetails.timestampMillis` | Within the last few minutes |
| `appIntegrity.appRecognitionVerdict` | `PLAY_RECOGNIZED` |
| `appIntegrity.certificateSha256Digest` | Contains your app signing certificate's digest |
| `deviceIntegrity.deviceRecognitionVerdict` | Contains `MEETS_DEVICE_INTEGRITY` |
| `accountDetails.appLicensingVerdict` | `LICENSED` (optional) |

Debug builds installed outside Play return `UNRECOGNIZED_VERSION`. Use Play Console's internal testing track, or its test-response settings, while developing.

## iOS: device registration (App Attest attestation)

Input: `keyId` (base64), `attestation` (base64 of the CBOR bytes), and `challenge`. First check that `challenge` was issued by you to this user, has not expired and has not been used, and mark it used.

Decode `attestation` from CBOR: `{fmt, attStmt: {x5c, receipt}, authData}`. Then follow Apple's [Validating apps that connect to your server](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server):

1. `fmt` is `apple-appattest`.
2. Verify the certificate chain `x5c` (credential certificate first) up to the Apple App Attestation Root CA.
3. `clientDataHash = SHA-256(UTF-8 bytes of challenge)`.
4. `nonce = SHA-256(authData ‖ clientDataHash)`.
5. The credential certificate's extension `1.2.840.113635.100.8.2` contains an octet string equal to `nonce`.
6. `SHA-256(credential public key as an uncompressed point)` equals the decoded `keyId`.
7. In `authData`: `rpIdHash` (bytes 0–31) equals `SHA-256("TEAMID.bundle.id")`.
8. `signCount` (bytes 33–36) is 0.
9. `aaguid` (bytes 37–52) is `appattestdevelop` for development or `appattest` followed by seven `0x00` bytes for production.
10. `credentialId` equals the decoded `keyId`.

Store `{userId, keyId, publicKey, signCount: 0, receipt}`. The receipt can later be exchanged with Apple for a fraud-risk metric.

## iOS: check-in (App Attest assertion)

Input: `keyId`, `token` (base64 of the CBOR assertion), and `payload`.

1. Load the stored public key and counter for `keyId`. Reject the request if the key is unknown or belongs to a different user.
2. Decode `token` from CBOR: `{signature, authenticatorData}`.
3. `clientDataHash = SHA-256(UTF-8 bytes of payload)`. This is the digest from step 3 of the check-in.
4. `nonce = SHA-256(authenticatorData ‖ clientDataHash)`.
5. Verify `signature` (ECDSA P-256 with SHA-256, DER) over `nonce` with the stored public key.
6. `rpIdHash` in `authenticatorData` equals `SHA-256("TEAMID.bundle.id")`.
7. The counter in `authenticatorData` (bytes 33–36, big-endian) is greater than the stored counter. Then store the new value.

## Decision policy

Combine the attestation result with the report's own risk:

| Attestation | `report.riskLevel` | Suggested action |
|---|---|---|
| Valid | `low` | Accept |
| Valid | `medium` | Accept and flag for review |
| Valid | `high` | Reject, or require a selfie or supervisor approval |
| Invalid or missing | any | Reject, or treat as high risk |
| `unsupported` (old device, no Play services) | any | Your choice. Usually: accept, flag for review, and rely on server-side checks |

Because the server now trusts the report, it can also re-run route checks across check-ins. For example, it can flag impossible travel between two attested check-ins from different days or different devices of the same user.

## Limits

- Play Integrity has a daily request quota (10,000 by default, raisable in Play Console). Attest the check-in itself, not every location update.
- App Attest key generation is rate-limited by Apple. Register once per install, not per check-in.
- If `generateAssertion` reports an invalid key (for example after a device restore), the plugin clears the stored key and throws `notRegistered`. Register again.
