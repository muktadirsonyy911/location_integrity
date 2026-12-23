/// Registers the plugin on macOS, Windows and Linux.
///
/// Desktop platforms have no mock-location flag or attestation service that
/// the plugin uses, so only the Dart parts run: route analysis, geofences,
/// clock checks and scoring. Device checks report `available: false` and
/// check-ins are sent unattested.
class LocationIntegrityDartOnly {
  LocationIntegrityDartOnly._();

  /// Called by the Flutter plugin registrant.
  static void registerWith() {}
}
