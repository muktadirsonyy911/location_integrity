# location_integrity

[![CI](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml/badge.svg)](https://github.com/muktadirsonyy911/location_integrity/actions/workflows/ci.yml)

Detect fake GPS check-ins in Flutter field-force, attendance and delivery apps, and verify them on your server.

| Package | What it does | |
|---|---|---|
| [`location_integrity`](packages/location_integrity) | Flutter plugin. Scores each check-in on the device (mock location, impossible travel, synthetic routes, clock tampering, root/jailbreak and more) and attests the report with Play Integrity or App Attest. | [![pub](https://img.shields.io/pub/v/location_integrity.svg)](https://pub.dev/packages/location_integrity) |
| [`location_integrity_server`](packages/location_integrity_server) | Pure Dart. Verifies the attested reports on your backend and returns accept / review / reject. | [![pub](https://img.shields.io/pub/v/location_integrity_server.svg)](https://pub.dev/packages/location_integrity_server) |

How they fit together: [packages/location_integrity/doc/attestation.md](packages/location_integrity/doc/attestation.md).

## Development

```sh
cd packages/location_integrity && flutter test
cd packages/location_integrity_server && dart test
```

## License

MIT
