# Contributing

Thanks for helping make fake check-ins harder. The most useful contributions:

1. **False-positive reports.** A genuine check-in that was flagged. Open a [false positive issue](https://github.com/muktadirsonyy911/location_integrity/issues/new?template=false_positive.yml) with the signal, device and the report JSON (remove anything personal; rounding coordinates to 3 decimals is fine).
2. **Fake-GPS apps we miss.** Open a [new spoofing app issue](https://github.com/muktadirsonyy911/location_integrity/issues/new?template=spoofing_app.yml) with the Google Play link and package name.
3. **Bug fixes and new signals.** Open an issue first for anything large, so we can agree on the approach.

## Development

```sh
git clone https://github.com/muktadirsonyy911/location_integrity.git
cd location_integrity/packages/location_integrity
flutter pub get
flutter analyze && flutter test

cd ../location_integrity_server
dart pub get
dart analyze --fatal-infos && dart test

cd ../../services/verifier   # the Docker verifier service
dart pub get
dart analyze --fatal-infos && dart test
```

Before opening a pull request:

- Run `dart format .` in each package you changed.
- Add a test for every new signal or bug fix.
- Add a line to the package's `CHANGELOG.md`.
- Keep new signals explainable: every finding needs a weight and a readable message.
- If you change thresholds, check false positives on real data:
  `flutter test test/real_traces_test.dart --dart-define=TRACES_DIR=/path/to/gpx`

Native code is in `packages/location_integrity/android` (Kotlin) and `packages/location_integrity/ios` (Swift). The integration tests in `example/integration_test` run it on a device or emulator.

## Code of conduct

Be kind and constructive. Harassment of any kind is not accepted.

By contributing, you agree that your contribution is licensed under the MIT License.
