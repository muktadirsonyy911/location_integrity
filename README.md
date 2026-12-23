# location_integrity

[![CI](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml/badge.svg)](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml)

Detect fake GPS check-ins in field-force, attendance and delivery apps (Flutter, native Android and native iOS), and verify them on your server.

| Package | What it does | |
|---|---|---|
| [`location_integrity`](packages/location_integrity) | Flutter plugin. Scores each check-in on the device (mock location, impossible travel, synthetic routes, clock tampering, root/jailbreak and more) and attests the report with Play Integrity or App Attest. | [![pub](https://img.shields.io/pub/v/location_integrity.svg)](https://pub.dev/packages/location_integrity) |
| [`location_integrity_server`](packages/location_integrity_server) | Pure Dart. Verifies the attested reports on your backend and returns accept / review / reject. | [![pub](https://img.shields.io/pub/v/location_integrity_server.svg)](https://pub.dev/packages/location_integrity_server) |
| [`native/android`](native/android) | Native Android library for **Kotlin and Java** apps: the same detection and Play Integrity binding. | Source (Maven Central planned) |
| [`native/ios`](native/ios) | Native iOS library for **Swift** apps: the same detection and App Attest binding. | Swift Package Manager |
| [`services/verifier`](services/verifier) | Docker service. Runs the server package behind a small HTTP API, so backends in **Node.js, PHP, Python, Java or Go** get accept / review / reject with one call. | Docker |

The Dart, Kotlin and Swift libraries give identical findings, scores and JSON. All three must pass the same test vectors in [spec/](spec), and CI checks the check-in bodies that each native library produces against the server.

How they fit together: [packages/location_integrity/doc/attestation.md](packages/location_integrity/doc/attestation.md).

<p>
  <img src="packages/location_integrity/doc/screenshots/1_normal.png" width="160" alt="Normal walk, risk score 0">
  <img src="packages/location_integrity/doc/screenshots/2_teleport.png" width="160" alt="Teleport flagged">
  <img src="packages/location_integrity/doc/screenshots/3_joystick.png" width="160" alt="Joystick spoofer flagged">
  <img src="packages/location_integrity/doc/screenshots/4_clock.png" width="160" alt="Clock tampering flagged">
</p>

## What makes it different

Mock-location flags and Play Integrity / App Attest wrappers already exist on pub.dev. This project adds the parts an attendance system needs on top of them:

- analysis of the route over time, not just one fix
- the fake-GPS app currently selected for mock locations
- attestation bound to the location report itself
- a pure-Dart server verifier, including App Attest

See [How it compares](packages/location_integrity#how-it-compares).

## Development

```sh
cd packages/location_integrity && flutter test
cd packages/location_integrity_server && dart test
cd native/android && ./gradlew :location-integrity:testDebugUnitTest
swift test        # native iOS library, from the repository root
```

## Contributing

False-positive reports, new fake-GPS apps and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately as described in [SECURITY.md](SECURITY.md).

## License

MIT
