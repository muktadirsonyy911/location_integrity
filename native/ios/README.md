# LocationIntegrity for iOS (Swift)

The native iOS library behind [`location_integrity`](../../packages/location_integrity). It detects fake GPS and tampered check-ins in apps that do not use Flutter.

- **Location analysis.** Detects simulated locations (iOS 15+), impossible travel, synthetic routes made with spoofing tools, speed mismatch, repeated coordinates, stale fixes and a device clock that was changed.
- **Device checks.** Detects jailbreaks, including rootless ones, the simulator, Frida and Substrate hooks, and an attached debugger.
- **Attestation.** Signs each report with **App Attest**. Your server can then prove that your genuine app on a real Apple device produced the report and that nobody edited it.
- **Same results everywhere.** The findings, scores and JSON match the Flutter and Android libraries exactly. Every port runs the same test vectors, generated from the reference implementation ([spec/](../../spec)).

iOS 14+ · Swift 5.9+ · async/await · no dependencies

## Install

In Xcode, choose **File › Add Package Dependencies…**, then enter:

```
https://github.com/muktadirsonyy911/location_integrity
```

You can also add it in `Package.swift`:

```swift
.package(url: "https://github.com/muktadirsonyy911/location_integrity", branch: "main")
```

The `Package.swift` is at the repository root. The sources are in this folder.

To check for jailbreak store apps, add `cydia`, `sileo` and `zbra` to `LSApplicationQueriesSchemes` in your Info.plist. For attestation, add the **App Attest** capability.

## Use

```swift
import LocationIntegrity

let integrity = LocationIntegrity()                    // one per signed-in user; an actor

let report = await integrity.verify(LocationSample(location: location))
if !report.isTrusted {
    print(report.summary)                              // "High risk (60/100): The platform flagged ..."
}
```

Add a geofence, and send the result to your server with App Attest:

```swift
let integrity = LocationIntegrity(
    attestation: AttestationOptions(
        getChallenge: { try await api.challenge() },
        registerDevice: { registration in try await api.register(registration.jsonObject()) }
    )
)
let office = CircularGeofence(center: GeoCoordinate(latitude: 23.8103, longitude: 90.4125), radiusMeters: 100)

let checkIn = try await integrity.checkIn(LocationSample(location: location), geofence: office)
try await api.postCheckIn(checkIn.jsonData())          // verify it with location_integrity_server
```

On the first attested check-in, the library creates an App Attest key and sends the registration to your `registerDevice` closure. Later check-ins only add an assertion. When App Attest is unavailable, for example in the simulator, `checkIn` still returns the report. It is marked unattested and gives the reason, and your server decides what to do with it.

Clock tampering against your server's time:

```swift
await integrity.syncTrustedTime(serverDate)            // for example from the HTTP Date header
```

## Pieces you can use on their own

| Type | Use |
|---|---|
| `LocationAnalyzer` | Route analysis only. It uses only Foundation, so it also runs on macOS and Linux servers. |
| `DeviceChecker` | Device checks only |
| `ReportAttestor` | App Attest registration and assertions for a report you built yourself |
| `GeoMath`, `CircularGeofence`, `PolygonGeofence` | Distance, bearing and geofences |

## Server

`checkIn.jsonData()` is the same body the Flutter package sends. Verify it with any of these:

- [`location_integrity_server`](../../packages/location_integrity_server) (Dart)
- the [Docker verifier](../../services/verifier) (Node.js, PHP, Python and others)

CI generates bodies with this library, signed with a test App Attest key, and checks them against the server (`spec/native/ios-check-ins.json`).

## Development

From the repository root:

```sh
swift test                                                         # macOS: spec vectors, server fixtures
xcodebuild -scheme LocationIntegrity -destination 'platform=iOS Simulator,name=<your simulator>' test
```

iOS does not let apps detect other installed apps, Developer Mode or the auto-time setting. Those signals exist only on Android. The privacy manifest declares the use of `UserDefaults` (CA92.1), which stores the App Attest key id.
