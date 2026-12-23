# location_integrity

[![CI](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml/badge.svg)](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml)
[![pub](https://img.shields.io/pub/v/location_integrity.svg)](https://pub.dev/packages/location_integrity)
[![likes](https://img.shields.io/pub/likes/location_integrity)](https://pub.dev/packages/location_integrity/score)
[![pub points](https://img.shields.io/pub/points/location_integrity)](https://pub.dev/packages/location_integrity/score)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/muktadirsonyy911/location_integrity/blob/main/LICENSE)

Detect fake GPS check-ins in Flutter field-force, attendance and delivery apps. Runs on Android, iOS, web, macOS, Windows and Linux.

Device security packages tell you whether the *phone* looks tampered with. `location_integrity` asks a narrower question: **is this check-in believable?** It looks at each fix and at the route over time, catches tricks used in attendance fraud (fake-GPS joystick apps, teleporting, setting the clock back), and adds native device checks as supporting signals. Everything is combined into one **0–100 risk score**, and every finding comes with a readable reason you can store with the check-in and send to your server as JSON.

Highlights:

- **Route analysis, not just a mock flag.** Joystick spoofers tend to move at a near-constant speed in a near-perfect straight line, while real GPS jitters. A pin that moves while the measured Doppler speed stays near zero is flagged too.
- **Clock tampering signals.** A GNSS fix timestamped ahead of the device clock suggests the clock was set back. If you sync your server's time, a device clock that is off by more than `maxClockSkew` (2 minutes by default) is flagged.
- **Attestation of the report itself.** Each report can be bound to a Play Integrity (Android) or App Attest (iOS) token that covers a hash of that exact report and a single-use server nonce. Your server can then check that this specific check-in came from your app on a genuine device and was not altered or replayed.
- **Explainable and auditable.** Each finding has a weight and a reason, and `report.toJson()` gives a versioned payload for your backend.
- **No permissions, no location plugin lock-in.** You pass in fixes from `geolocator` or anything else.

<p>
  <img src="https://raw.githubusercontent.com/muktadirsonyy911/location_integrity/main/packages/location_integrity/doc/screenshots/1_normal.png" width="160" alt="Normal walk, risk score 0">
  <img src="https://raw.githubusercontent.com/muktadirsonyy911/location_integrity/main/packages/location_integrity/doc/screenshots/2_teleport.png" width="160" alt="Teleport flagged">
  <img src="https://raw.githubusercontent.com/muktadirsonyy911/location_integrity/main/packages/location_integrity/doc/screenshots/3_joystick.png" width="160" alt="Joystick spoofer flagged">
  <img src="https://raw.githubusercontent.com/muktadirsonyy911/location_integrity/main/packages/location_integrity/doc/screenshots/4_clock.png" width="160" alt="Clock tampering flagged">
</p>

## How it compares

Several good packages already cover parts of this problem. This one is built from these parts for one job, deciding whether an attendance or field-visit check-in can be trusted:

| | Mock-location packages (e.g. `detect_fake_location`, `fake_gps_detector`) | Integrity packages (e.g. `device_integrity`, `app_attest`) | `location_integrity` |
|---|:-:|:-:|:-:|
| Mock location flag | ✓ | | ✓ |
| Route analysis over time (impossible speed, synthetic routes, speed mismatch, time travel) | | | ✓ |
| Clock tampering signals | | | ✓ |
| Fake-GPS app that is *currently selected* as the mock location app (Android) | | | ✓ |
| Root, emulator and hooking checks | some | | ✓ |
| Play Integrity / App Attest tokens | | ✓ | ✓ |
| Token bound to the hash of the location report and a server nonce | | | ✓ |
| Pure-Dart server verifier, App Attest included ([`location_integrity_server`](https://pub.dev/packages/location_integrity_server)) | | | ✓ |
| Geofences, 0–100 risk score, readable reasons and JSON audit log | | | ✓ |
| False-positive rate measured on real GPS traces ([details](#how-it-is-tested)) | | | ✓ |

Based on the packages' pub.dev pages in December 2026. If you only need a single mock-location flag, a smaller package is enough. If a package here is described wrongly, please [open an issue](https://github.com/muktadirsonyy911/location_integrity/issues).

## Quick start

### 1. Install

```yaml
dependencies:
  location_integrity: ^0.1.0
```

No permissions or setup are needed for the basic checks. The package does not fetch locations itself: keep using `geolocator` (or any location plugin) and pass each fix in.

### 2. Check a location

```dart
import 'package:location_integrity/location_integrity.dart';

final integrity = LocationIntegrity(); // keep one per signed-in user

final position = await Geolocator.getCurrentPosition();
final report = await integrity.verify(
  LocationSample.fromGeolocator(position.toJson()),
);

if (!report.isTrusted) {
  print(report.summary);
  // High risk (85/100): Selected as mock location app: com.lexa.fakegps; Device is rooted
}
```

That's it. `verify` runs every check and gives you a score, a level and the reasons.

### 3. Verify on your server (recommended)

On-device checks can be bypassed by a skilled attacker. To make reports hard to forge, let the package attest them and verify them on your server. You only provide two API calls:

```dart
final integrity = LocationIntegrity(
  attestation: AttestationOptions(
    cloudProjectNumber: 123456789012,        // Android: your Google Cloud project number
    getChallenge: () => api.getChallenge(),  // GET  /attest/challenge
    registerDevice: (body) => api.registerDevice(body), // POST /attest/register (iOS, once)
  ),
);

final checkIn = await integrity.checkIn(
  LocationSample.fromGeolocator(position.toJson()),
  geofence: office,
);
await api.submitCheckIn(checkIn.toJson());  // POST /checkin
```

`checkIn` handles iOS device registration, nonces and Play Integrity / App Attest for you. If a device cannot attest (no Play services, simulator, outage), you still get the report, marked unattested, and your server decides.

On a Dart backend, [`location_integrity_server`](https://pub.dev/packages/location_integrity_server) verifies it in one call:

```dart
final result = await verifier.verifyCheckIn(body, subject: userId);
// result.decision: accept, review or reject
```

Node.js, PHP, Python or any other backend: run the [verifier Docker service](https://github.com/muktadirsonyy911/location_integrity/tree/main/services/verifier) and make one HTTP call, with examples for Express, Laravel and FastAPI. The protocol itself is in [doc/attestation.md](doc/attestation.md).

## Reading the report

| Property | What it gives you |
|---|---|
| `isTrusted` | `true` when the risk level is low |
| `riskLevel` | `low`, `medium` or `high`. A common policy: accept, flag for review, reject |
| `riskScore` | 0–100 |
| `summary` | One readable line for logs or a supervisor screen |
| `reasons` | Each reason as text, most serious first |
| `has(signal)` | Whether a specific signal fired, for example `IntegritySignal.mockLocation` |
| `insideGeofence` | `true`/`false` when you passed a geofence, else `null` |
| `toJson()` | The full versioned report, to store with the check-in |

Avoid showing `reasons` to the person checking in. Detailed feedback helps someone tune their spoofing. A neutral message such as "We could not verify your location" works better.

## Recipes

### Geofences

```dart
const outlet = CircularGeofence(
  center: GeoCoordinate(23.8103, 90.4125),
  radiusMeters: 100,
);

final warehouse = PolygonGeofence(const [
  GeoCoordinate(23.8100, 90.4120),
  GeoCoordinate(23.8100, 90.4130),
  GeoCoordinate(23.8110, 90.4130),
  GeoCoordinate(23.8110, 90.4120),
]);

final report = await integrity.verify(sample, geofence: outlet);
if (report.insideGeofence == false) { /* not at the outlet */ }
```

GPS error is forgiven up to the sample's accuracy (capped by `maxGeofenceToleranceMeters`). Being outside does **not** raise the risk score, because it is a business rule rather than tampering.

### Without geolocator

```dart
final sample = LocationSample(
  latitude: lat,
  longitude: lng,
  timestamp: fixTime,
  accuracy: accuracyMeters,   // optional
  isMocked: platformMockFlag, // optional
  speed: measuredSpeedMs,     // optional: only if measured, otherwise null
);
```

### Catch clock tampering

Whenever your server responds, pass it the server's time, for example from the `Date` header:

```dart
integrity.syncTrustedTime(HttpDate.parse(response.headers['date']!));
```

If the device clock is more than `maxClockSkew` (default 2 minutes) away from server time, reports include `clockTampering`, and `report.checkedAt` uses the corrected time. Even without server time, a GNSS fix timestamped ahead of the device clock is flagged.

### Audit payload

`report.toJson()` returns plain JSON:

```json
{
  "schemaVersion": 1,
  "riskScore": 85,
  "riskLevel": "high",
  "trusted": false,
  "insideGeofence": true,
  "checkedAt": "2026-01-01T09:00:00.000Z",
  "sample": {"lat": 23.81, "lng": 90.41, "timestamp": "2026-01-01T09:00:00.000Z", "accuracy": 8},
  "findings": [
    {"signal": "mockAppActive", "weight": 55, "message": "Selected as mock location app: com.lexa.fakegps"},
    {"signal": "spoofingAppInstalled", "weight": 30, "message": "Fake GPS apps installed: com.lexa.fakegps"}
  ],
  "device": {"available": true, "isRooted": false, "activeMockApps": ["com.lexa.fakegps"], "...": "..."}
}
```

Use **one `LocationIntegrity` instance per signed-in session** so it can compare fixes over time, and call `reset()` on sign-out.

### Tuning

```dart
final integrity = LocationIntegrity(
  config: const IntegrityConfig(
    maxSpeedKmh: 150,                 // ground-only workforce
    repeatedCoordinateCount: 0,       // disable if your app polls faster than GPS updates
    maxGeofenceToleranceMeters: 15,   // forgive up to 15 m of GPS error at the fence
    weights: {IntegritySignal.developerMode: 0},
    spoofingPackages: [...defaultSpoofingPackages, 'com.example.fakegps'],
  ),
);
```

Being outside a geofence is reported in `insideGeofence` and does **not** raise the risk score, because it is a business rule rather than tampering.

## All checks

Web, macOS, Windows and Linux run every **Dart** check below (route analysis, geofences, clock checks, scoring and JSON), so a web attendance portal or a desktop kiosk gets the same findings and scores as the phone apps. Native device checks and attestation exist only on Android and iOS; elsewhere `report.device.available` is `false` and `checkIn` sends the report unattested, which your server can send for review.

| Check | Android | iOS | Where it runs |
|---|:---:|:---:|---|
| Mock location flag (from your location plugin) | ✅ | ✅ | Dart |
| Impossible travel speed (GPS error subtracted) | ✅ | ✅ | Dart |
| Time travel (fix older than the previous one) | ✅ | ✅ | Dart |
| Stale fix | ✅ | ✅ | Dart |
| Frozen / repeated coordinates | ✅ | ✅ | Dart |
| Implausibly precise or poor accuracy | ✅ | ✅ | Dart |
| Moving pin with zero measured speed | ✅ | ✅ | Dart |
| Synthetic route (constant speed, perfectly straight) | ✅ | ✅ | Dart |
| Fix timestamped ahead of the device clock | ✅ | ✅ | Dart |
| Device clock vs trusted server time | ✅ | ✅ | Dart |
| Circle and polygon geofences with GPS tolerance | ✅ | ✅ | Dart |
| Root / jailbreak | ✅ | ✅ | Native |
| Emulator / simulator | ✅ | ✅ | Native |
| Hooking frameworks (Frida, Xposed, Substrate) | ✅ | ✅ | Native |
| Installed fake-GPS apps | ✅ | — | Native |
| Fake-GPS app selected as mock location app | ✅ | — | Native |
| Automatic date and time turned off | ✅ | — | Native |
| Report attestation (Play Integrity / App Attest) | ✅ | ✅ | Native + your server |
| Developer options / USB debugging | ✅ | — | Native |
| Debugger attached | ✅ | ✅ | Native |

## Platform setup

### Android

No permissions are needed. Attestation uses Play Integrity, which needs a Google Cloud project linked in Play Console (see [doc/attestation.md](doc/attestation.md)). The plugin's manifest declares the default root-manager and fake-GPS packages in `<queries>`, so it works on Android 11+ without `QUERY_ALL_PACKAGES`. If you add your own `spoofingPackages`, declare them in your app's `AndroidManifest.xml`:

```xml
<queries>
  <package android:name="com.example.fakegps" />
</queries>
```

### Web, macOS, Windows, Linux

No setup. Browsers do not report mock locations, so `isMocked` stays `null`; all other Dart checks apply.

### iOS

To enable the jailbreak URL-scheme check, add to `Info.plist`:

```xml
<key>LSApplicationQueriesSchemes</key>
<array>
  <string>cydia</string>
  <string>sileo</string>
  <string>zbra</string>
</array>
```

Device checks need no other configuration. For attestation, add the **App Attest** capability to your Runner target in Xcode (see [doc/attestation.md](doc/attestation.md)).

## Limitations

Read this before relying on the package:

- **Client-side checks can be bypassed.** A skilled attacker with a rooted or jailbroken device can hide from every check here. Treat the report as a strong signal, store it with each check-in, and make final decisions on your server. For stronger guarantees, use `ReportAttestor` and verify the token on your server (see [doc/attestation.md](doc/attestation.md)).
- **Magisk can hide or rename itself**, so a "not rooted" result is not proof.
- **The default fake-GPS package list covers 11 popular apps.** Review it against the apps common in your market.
- **Repeated identical coordinates** can be a false positive on some devices when stationary, or if you sample faster than the GPS updates. Disable the check with `repeatedCoordinateCount: 0` if needed.
- **Speed mismatch needs a measured speed.** Some APIs return `0` when they have no speed. Pass `speed` only when it was measured (with `geolocator`, when `speedAccuracy > 0`), otherwise leave it `null` and the check is skipped.
- **Synthetic-route detection is a heuristic.** It needs several fast, consecutive fixes, and its thresholds are strict to avoid flagging real driving. Tune or disable it with `syntheticWindow`, `syntheticMaxSpeedVariation` and `syntheticMaxBearingDeviation`.
- **Active mock app detection** reads Android AppOps for the configured packages. Some ROMs restrict this. When it cannot be read, the result is "not active".
- **Planar polygon math** is accurate for geofences up to a few kilometers. Polygons crossing the antimeridian are not supported.

## How it is tested

- **Unit tests** (`flutter test`) cover every analyzer signal, geofences, scoring, JSON and attestation flows. They also run in Chrome (`flutter test --platform chrome`), so the web build is checked against the same results.
- **Shared test vectors** ([spec/](https://github.com/muktadirsonyy911/location_integrity/tree/main/spec)) generated from this package are reproduced exactly by the native [Android](https://github.com/muktadirsonyy911/location_integrity/tree/main/native/android) and [iOS](https://github.com/muktadirsonyy911/location_integrity/tree/main/native/ios) libraries and by the web build.
- **Real GPS traces.** `test/real_traces_test.dart` replays recorded GPX tracks through the analyzer. On 10 public OpenStreetMap traces (16,528 fixes, about 280 km of walking, cycling and driving), it produced no impossible-speed, time-travel, synthetic-route or speed-mismatch findings. The only finding was `repeatedCoordinates` on 0.53% of fixes, from stationary loggers (weight 25, below the default review threshold). Run it on your own data:
  ```sh
  flutter test test/real_traces_test.dart --dart-define=TRACES_DIR=/path/to/gpx
  ```
- **On-device integration tests** (`example/integration_test`) run the native checks on an Android emulator (Play Store image) and the iOS simulator. On Android, they also confirm active mock app detection, the automatic time setting, and Play Integrity error handling:
  ```sh
  cd example
  adb shell appops set dev.muktadir.location_integrity_example android:mock_location allow
  adb shell settings put global auto_time 0
  flutter test integration_test --dart-define=EXPECT_EMULATOR=true \
    --dart-define=MOCK_APP_PACKAGE=dev.muktadir.location_integrity_example \
    --dart-define=EXPECT_AUTO_TIME_OFF=true
  ```

## Roadmap

- More hooking signatures

## Contributing

Issues and pull requests are welcome, especially **false-positive reports** and **new fake-GPS apps** from your market. See [CONTRIBUTING.md](https://github.com/muktadirsonyy911/location_integrity/blob/main/CONTRIBUTING.md). If this package helps you, a 👍 on pub.dev or a ⭐ on GitHub helps others find it.

## License

MIT
