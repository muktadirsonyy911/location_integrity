/// Web registration for location_integrity. Apps do not import this
/// library; Flutter registers it automatically.
library;

import 'package:flutter_web_plugins/flutter_web_plugins.dart';

/// Registers the plugin on the web.
///
/// Browsers give no access to device integrity or attestation, so only the
/// Dart parts run: route analysis, geofences, clock checks and scoring.
/// Device checks report `available: false` and check-ins are sent
/// unattested, which your server can treat as "review".
class LocationIntegrityWeb {
  LocationIntegrityWeb._();

  /// Called by the Flutter web plugin registrant.
  static void registerWith(Registrar registrar) {}
}
