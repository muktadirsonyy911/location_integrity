import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_integrity.dart';

/// Runs the native device checks. Implement this to supply a fake in tests.
abstract interface class NativeChecker {
  /// Runs the checks. [spoofingPackages] are Android package names of
  /// fake-GPS apps to look for.
  Future<DeviceIntegrity> checkDevice({List<String> spoofingPackages});
}

/// The default [NativeChecker], backed by a platform channel.
class MethodChannelNativeChecker implements NativeChecker {
  /// Creates the checker.
  const MethodChannelNativeChecker();

  /// The channel shared with the Kotlin and Swift implementations.
  static const MethodChannel channel =
      MethodChannel('dev.muktadir/location_integrity');

  /// Whether this platform has the native checks: Android and iOS only.
  /// Elsewhere (web, macOS, Windows, Linux) nothing answers the channel,
  /// and on the web a call would never complete, so it is not made.
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<DeviceIntegrity> checkDevice({
    List<String> spoofingPackages = const [],
  }) async {
    if (!isSupported) return DeviceIntegrity.unavailable;
    final raw = await channel.invokeMapMethod<String, Object?>(
      'checkDevice',
      {'spoofingPackages': spoofingPackages},
    );
    return raw == null
        ? DeviceIntegrity.unavailable
        : DeviceIntegrity.fromMap(raw);
  }
}
