# location_integrity

[![CI](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml/badge.svg)](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml)

Detect fake GPS check-ins in Flutter field-force, attendance and delivery apps.

Device security packages tell you whether the *phone* looks tampered with. `location_integrity` asks a narrower question: **is this check-in believable?** It looks at each fix and at the route over time, catches tricks used in attendance fraud (fake-GPS joystick apps, teleporting, setting the clock back), and adds native device checks as supporting signals. Everything is combined into one **0–100 risk score**, and every finding comes with a readable reason you can store with the check-in and send to your server as JSON.

Highlights:

- **Route analysis, not just a mock flag.** Joystick spoofers tend to move at a near-constant speed in a near-perfect straight line, while real GPS jitters. A pin that moves while the measured Doppler speed stays near zero is flagged too.
- **Clock tampering signals.** A GNSS fix timestamped ahead of the device clock suggests the clock was set back. If you sync your server's time, a device clock that is off by more than `maxClockSkew` (2 minutes by default) is flagged.
- **Attestation of the report itself.** Each report can be bound to a Play Integrity (Android) or App Attest (iOS) token that covers a hash of that exact report and a single-use server nonce. Your server can then check that this specific check-in came from your app on a genuine device and was not altered or replayed.
- **Explainable and auditable.** Each finding has a weight and a reason, and `report.toJson()` gives a versioned payload for your backend.
- **No permissions, no location plugin lock-in.** You pass in fixes from `geolocator` or anything else.

## Features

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

## Install

```yaml
dependencies:
  location_integrity: ^0.1.0
```

This package does **not** request location permission or fetch locations. Use your existing location plugin (for example `geolocator`) and pass each fix in.

## Usage

```dart
import 'package:location_integrity/location_integrity.dart';

final integrity = LocationIntegrity();

const outlet = CircularGeofence(
  center: GeoCoordinate(23.8103, 90.4125),
  radiusMeters: 100,
);

Future<void> checkIn(Position position) async {
  final report = await integrity.verify(
    LocationSample(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracy: position.accuracy,
      timestamp: position.timestamp,
      isMocked: position.isMocked,
      // Pass speed only when it was measured, otherwise leave it null.
      speed: position.speedAccuracy > 0 ? position.speed : null,
    ),
    geofence: outlet,
  );

  if (report.insideGeofence == false) {
    // Business rule: not at the outlet.
  }

  if (report.riskLevel == RiskLevel.high) {
    // Reject, or require a selfie / supervisor approval.
  } else if (report.riskLevel == RiskLevel.medium) {
    // Accept but flag for review.
  }

  // Store the full, versioned report with the check-in.
  await api.submitCheckIn(report: report.toJson());
}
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

### Attest reports for your server

On-device checks can be bypassed by a skilled attacker. Attestation makes that much harder: the server verifies that the report came from your real app on a genuine device and was not changed on the way.

```dart
final attestor = ReportAttestor(cloudProjectNumber: 123456789012); // Android

if (await attestor.needsRegistration()) {                          // iOS, once
  final reg = await attestor.registerDevice(challenge: await api.challenge());
  await api.registerDevice(reg.toJson());
}

final attested = await attestor.attest(report, nonce: await api.challenge());
await api.checkIn(attested.toJson());
```

Setup steps, the exact hashing scheme and the server-side verification checklist are in [doc/attestation.md](doc/attestation.md). For a Dart backend, [`location_integrity_server`](https://pub.dev/packages/location_integrity_server) implements all of it.

### Polygon geofences

```dart
final warehouse = PolygonGeofence(const [
  GeoCoordinate(23.8100, 90.4120),
  GeoCoordinate(23.8100, 90.4130),
  GeoCoordinate(23.8110, 90.4130),
  GeoCoordinate(23.8110, 90.4120),
]);
```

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

## Platform setup

### Android

No permissions are needed. Attestation uses Play Integrity, which needs a Google Cloud project linked in Play Console (see [doc/attestation.md](doc/attestation.md)). The plugin's manifest declares the default root-manager and fake-GPS packages in `<queries>`, so it works on Android 11+ without `QUERY_ALL_PACKAGES`. If you add your own `spoofingPackages`, declare them in your app's `AndroidManifest.xml`:

```xml
<queries>
  <package android:name="com.example.fakegps" />
</queries>
```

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
- **The default fake-GPS package list is small.** Review it against the apps common in your market.
- **Repeated identical coordinates** can be a false positive on some devices when stationary, or if you sample faster than the GPS updates. Disable the check with `repeatedCoordinateCount: 0` if needed.
- **Speed mismatch needs a measured speed.** Some APIs return `0` when they have no speed. Pass `speed` only when it was measured (with `geolocator`, when `speedAccuracy > 0`), otherwise leave it `null` and the check is skipped.
- **Synthetic-route detection is a heuristic.** It needs several fast, consecutive fixes, and its thresholds are strict to avoid flagging real driving. Tune or disable it with `syntheticWindow`, `syntheticMaxSpeedVariation` and `syntheticMaxBearingDeviation`.
- **Active mock app detection** reads Android AppOps for the configured packages. Some ROMs restrict this. When it cannot be read, the result is "not active".
- **Planar polygon math** is accurate for geofences up to a few kilometers. Polygons crossing the antimeridian are not supported.

## Roadmap

- Server-side route analysis across check-ins (impossible travel between days or devices) in `location_integrity_server`
- More hooking signatures and background-thread native checks

## Contributing

Issues and pull requests are welcome. Please run `flutter analyze` and `flutter test` before opening a PR.

## License

MIT
