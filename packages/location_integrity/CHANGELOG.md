## 0.1.4

* Web, macOS, Windows and Linux support. Route analysis, geofences, clock checks, scoring and JSON run on every platform; device checks report `available: false` and check-ins are sent unattested where there is no native side.
* Fix: on the web, `verify` and `checkDevice` no longer wait on a platform channel that nothing answers.
* Tests also run in Chrome, including the shared test vectors.

## 0.1.3

* iOS privacy manifest: declare `UserDefaults` access (reason CA92.1). App Attest stores its key id there; without the declaration App Store Connect can flag the build.
* Shared test vectors (`spec/test-vectors.json`) generated from this package, used by the new native Android and iOS libraries to give identical results.

## 0.1.2

* Screenshots on pub.dev, badges, and contribution guide.
* Example app: switch to include or skip device checks.

## 0.1.1

* README: "How it compares" section.

## 0.1.0

* Initial release.
* Dart analysis: mock flag, impossible speed (accuracy-aware), time travel, stale fixes, repeated coordinates, suspicious and poor accuracy.
* Circular and polygon geofences with GPS-error tolerance.
* Native checks on Android and iOS: root/jailbreak, emulator/simulator, Frida/Xposed/Substrate, debugger; on Android also fake-GPS apps and developer options.
* Weighted 0–100 risk score with configurable weights and thresholds.
* Route analysis: speed mismatch (moving pin with zero measured Doppler speed) and synthetic movement (constant speed in a straight line).
* Clock tampering: fixes timestamped ahead of the device clock, and device clock vs trusted server time via `syncTrustedTime`.
* Android: fake-GPS app selected as the active mock location app (AppOps), and automatic date and time turned off.
* `toJson()` on reports, findings, samples and device results, with a versioned schema, for audit logs.
* `ReportAttestor`: binds a report and a server nonce to a Play Integrity standard token (Android) or an App Attest assertion (iOS), with one-time App Attest key registration. Server verification guide in `doc/attestation.md`.
* `LocationIntegrity.checkIn` with `AttestationOptions`: one call that verifies, registers the iOS key on first use, fetches nonces, attests, and falls back to an unattested report. `CheckIn.toJson()` is the body to send to your server.
* `LocationSample.fromGeolocator(position.toJson())`: builds a sample from geolocator without depending on it, using speed only when it was measured.
* `IntegrityReport.summary` and `reasons` for logs and review screens.
* Native device checks run off the main thread on Android and iOS.
* `minImpossibleTravelMeters` (default 250 m): short GPS jumps are no longer reported as impossible speed. Chosen by replaying 16,528 real recorded fixes; `test/real_traces_test.dart` replays your own GPX files.
* Default fake-GPS package list extended to 11 apps, all checked against Google Play listings.
