# location-integrity for Android (Kotlin and Java)

The native Android library behind [`location_integrity`](../../packages/location_integrity). It detects fake GPS and tampered check-ins in apps that do not use Flutter.

- **Location analysis.** Checks for mock locations, impossible travel, synthetic joystick routes, speed mismatch, repeated coordinates, stale fixes and a device clock that was changed.
- **Device checks.** Detects root, emulators, Frida and Xposed hooks, installed fake-GPS apps, the fake-GPS app currently selected for mock locations, auto-time turned off and an attached debugger.
- **Attestation.** Binds the report to a Play Integrity token, so your server can prove the app produced the report and nobody edited it.
- **Same results everywhere.** The findings, scores and JSON match the Flutter and iOS libraries exactly. Every port runs the same test vectors, generated from the reference implementation ([spec/](../../spec)).

minSdk 24 · Kotlin and Java · Play Integrity 1.4

## Install

Maven Central publishing is not done yet. Until then, add the source as a composite build. The coordinates will stay the same once it is published.

```kotlin
// settings.gradle.kts
includeBuild("../location_integrity/native/android")

// app/build.gradle.kts
dependencies {
    implementation("io.github.muktadirsonyy911:location-integrity:0.1.0")
}
```

The library's manifest adds the `<queries>` entries it needs to see root managers and fake-GPS apps. You need no extra permissions beyond the location permission your app already requests.

## Kotlin

```kotlin
val integrity = LocationIntegrity(context)            // one per signed-in user

val report = withContext(Dispatchers.IO) {            // device checks read files
    integrity.verify(LocationSample.fromLocation(location))
}
if (!report.isTrusted) {
    Log.w("checkin", report.summary)                  // "High risk (60/100): The platform flagged ..."
}
```

Add a geofence, and send the result to your server with an attestation:

```kotlin
val integrity = LocationIntegrity(
    context,
    attestation = AttestationOptions(
        cloudProjectNumber = 123456789012,
        challengeProvider = { api.getChallenge() },   // called on a background thread
    ),
)
val office = CircularGeofence(GeoCoordinate(23.8103, 90.4125), radiusMeters = 100.0)

val checkIn = withContext(Dispatchers.IO) {
    integrity.checkIn(LocationSample.fromLocation(location), office)
}
api.postCheckIn(checkIn.toJson().toString())          // verify it with location_integrity_server
```

## Java

```java
LocationIntegrity integrity = new LocationIntegrity(context);

integrity.verifyAsync(LocationSample.fromLocation(location), null, new Callback<IntegrityReport>() {
    @Override public void onSuccess(IntegrityReport report) {   // on the main thread
        if (!report.isTrusted()) showWarning(report.getSummary());
    }
    @Override public void onError(Exception error) { }
});
```

To configure it, use the builder:

```java
IntegrityConfig config = IntegrityConfig.builder()
        .maxSpeedKmh(200)
        .weight(IntegritySignal.mockLocation, 80)
        .build();
LocationIntegrity integrity = new LocationIntegrity(context, config, null);
```

## Pieces you can use on their own

| Class | Use |
|---|---|
| `LocationAnalyzer` | Pure Kotlin route analysis: no Android APIs, so it also runs on a JVM server |
| `DeviceChecker` | Device checks only |
| `ReportAttestor` | Play Integrity binding for a report you built yourself |
| `GeoMath`, `CircularGeofence`, `PolygonGeofence` | Distance, bearing and geofences |

## Server

`checkIn.toJson()` is the same body the Flutter package sends. Verify it with any of these:

- [`location_integrity_server`](../../packages/location_integrity_server) (Dart)
- the [Docker verifier](../../services/verifier) (Node.js, PHP, Python and others)

CI generates bodies with this library and checks them against the server (`spec/native/android-check-ins.json`).

## Development

```sh
./gradlew :location-integrity:testDebugUnitTest            # spec vectors, server fixtures, Java interop
./gradlew :location-integrity:connectedDebugAndroidTest    # on a device or emulator
```

The checks here are heuristics. Someone with full control of a rooted device can hide from any check made on the device. For that reason, the server-side attestation and route checks are part of the design.
