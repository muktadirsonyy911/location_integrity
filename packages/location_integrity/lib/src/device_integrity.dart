import 'package:flutter/foundation.dart';

import 'config.dart';
import 'report.dart';

/// Results of the native device checks.
@immutable
class DeviceIntegrity {
  /// Creates a device integrity result.
  const DeviceIntegrity({
    this.isRooted = false,
    this.isEmulator = false,
    this.isDeveloperMode = false,
    this.isDebuggerAttached = false,
    this.isHooked = false,
    this.spoofingApps = const [],
    this.activeMockApps = const [],
    this.isAutoTimeDisabled = false,
    this.details = const [],
    this.available = true,
  });

  /// Result used when native checks cannot run (web, desktop, unit tests).
  static const DeviceIntegrity unavailable = DeviceIntegrity(available: false);

  /// Parses the map returned by the platform channel.
  factory DeviceIntegrity.fromMap(Map<String, Object?> map) {
    List<String> strings(Object? value) =>
        (value as List<Object?>?)?.whereType<String>().toList() ?? const [];
    return DeviceIntegrity(
      isRooted: map['isRooted'] == true,
      isEmulator: map['isEmulator'] == true,
      isDeveloperMode: map['isDeveloperMode'] == true,
      isDebuggerAttached: map['isDebuggerAttached'] == true,
      isHooked: map['isHooked'] == true,
      spoofingApps: strings(map['spoofingApps']),
      activeMockApps: strings(map['activeMockApps']),
      isAutoTimeDisabled: map['isAutoTimeDisabled'] == true,
      details: strings(map['details']),
    );
  }

  /// Rooted (Android) or jailbroken (iOS).
  final bool isRooted;

  /// Running on an emulator or simulator.
  final bool isEmulator;

  /// Developer options enabled (Android only; always `false` on iOS).
  final bool isDeveloperMode;

  /// A debugger is attached.
  final bool isDebuggerAttached;

  /// A hooking framework such as Frida or Xposed was detected.
  final bool isHooked;

  /// Installed fake-GPS apps found (Android only).
  final List<String> spoofingApps;

  /// Apps currently selected as the mock location app in developer options
  /// (Android only). Only apps in [IntegrityConfig.spoofingPackages] are
  /// checked.
  final List<String> activeMockApps;

  /// Automatic date and time is off (Android only; always `false` on iOS).
  final bool isAutoTimeDisabled;

  /// Native explanations of what was found.
  final List<String> details;

  /// `false` when the native checks could not run.
  final bool available;

  /// Converts the flags into weighted findings.
  List<IntegrityFinding> toFindings(IntegrityConfig config) {
    if (!available) return const [];
    final detailText = details.isEmpty ? '' : ' (${details.join('; ')})';
    return [
      if (isRooted)
        IntegrityFinding(
            IntegritySignal.rootedDevice,
            'Device is rooted or jailbroken$detailText',
            config.weightOf(IntegritySignal.rootedDevice)),
      if (isEmulator)
        IntegrityFinding(
            IntegritySignal.emulator,
            'Running on an emulator or simulator',
            config.weightOf(IntegritySignal.emulator)),
      if (isHooked)
        IntegrityFinding(
            IntegritySignal.hookingFramework,
            'Hooking framework detected$detailText',
            config.weightOf(IntegritySignal.hookingFramework)),
      if (activeMockApps.isNotEmpty)
        IntegrityFinding(
            IntegritySignal.mockAppActive,
            'Selected as mock location app: ${activeMockApps.join(', ')}',
            config.weightOf(IntegritySignal.mockAppActive)),
      if (spoofingApps.isNotEmpty)
        IntegrityFinding(
            IntegritySignal.spoofingAppInstalled,
            'Fake GPS apps installed: ${spoofingApps.join(', ')}',
            config.weightOf(IntegritySignal.spoofingAppInstalled)),
      if (isDebuggerAttached)
        IntegrityFinding(
            IntegritySignal.debuggerAttached,
            'A debugger is attached',
            config.weightOf(IntegritySignal.debuggerAttached)),
      if (isDeveloperMode)
        IntegrityFinding(
            IntegritySignal.developerMode,
            'Developer options are enabled',
            config.weightOf(IntegritySignal.developerMode)),
      if (isAutoTimeDisabled)
        IntegrityFinding(
            IntegritySignal.autoTimeDisabled,
            'Automatic date and time is turned off',
            config.weightOf(IntegritySignal.autoTimeDisabled)),
    ];
  }

  /// JSON form, suitable for audit logs and sending to a server.
  Map<String, Object?> toJson() => {
        'available': available,
        'isRooted': isRooted,
        'isEmulator': isEmulator,
        'isDeveloperMode': isDeveloperMode,
        'isDebuggerAttached': isDebuggerAttached,
        'isHooked': isHooked,
        'isAutoTimeDisabled': isAutoTimeDisabled,
        'spoofingApps': spoofingApps,
        'activeMockApps': activeMockApps,
        'details': details,
      };

  @override
  String toString() => 'DeviceIntegrity(available: $available, '
      'rooted: $isRooted, emulator: $isEmulator, hooked: $isHooked, '
      'devMode: $isDeveloperMode, debugger: $isDebuggerAttached, '
      'autoTimeOff: $isAutoTimeDisabled, spoofingApps: $spoofingApps, '
      'activeMockApps: $activeMockApps)';
}
