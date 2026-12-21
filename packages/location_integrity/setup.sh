#!/usr/bin/env bash
# One-time setup: generates the platform build files (Gradle, podspec, example
# app folders) with your installed Flutter version, then puts this package's
# native code in place and runs the checks.
set -euo pipefail
cd "$(dirname "$0")"

echo "==> Generating plugin platform files (existing files are kept)"
flutter create --template=plugin --platforms=android,ios \
  --org dev.muktadir -a kotlin -i swift \
  --project-name location_integrity .

echo "==> Generating example app platform folders"
(cd example && flutter create --org dev.muktadir.example --platforms=android,ios .)

echo "==> Removing template files this package does not use"
rm -f lib/location_integrity_platform_interface.dart \
      lib/location_integrity_method_channel.dart \
      test/location_integrity_method_channel_test.dart \
      example/integration_test/plugin_integration_test.dart \
      example/test/widget_test.dart \
      lib/location_integrity_pigeon.dart \
      lib/src/messages.g.dart \
      test/location_integrity_pigeon_test.dart
# Newer Flutter templates scaffold a Pigeon demo API; this package uses a
# plain MethodChannel, so drop the generated Pigeon files.
rm -rf pigeon android/src/test
find android ios -name 'Messages.g.*' -delete

echo "==> Installing the iOS implementation"
swift_file=$(find ios -name 'LocationIntegrityPlugin.swift' | head -n 1)
if [ -z "$swift_file" ]; then
  echo "Could not find the generated LocationIntegrityPlugin.swift" >&2
  exit 1
fi
cp tool/ios/*.swift "$(dirname "$swift_file")/"
echo "    -> $(dirname "$swift_file")"

echo "==> Checking"
flutter pub get
dart format lib test example/lib
flutter analyze
flutter test

echo "==> Done. Try: cd example && flutter run"
