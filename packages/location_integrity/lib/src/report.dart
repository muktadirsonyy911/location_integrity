import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'config.dart';
import 'device_integrity.dart';
import 'models.dart';

/// Something suspicious found while verifying a location.
enum IntegritySignal {
  /// The platform reported the fix as coming from a mock provider.
  mockLocation(60),

  /// The distance from the previous sample needs an impossible speed.
  impossibleSpeed(50),

  /// The sample's timestamp is earlier than the previous sample's.
  timeTravel(40),

  /// The device clock disagrees with the fix's timestamp or with trusted
  /// server time, a common way to fake attendance times.
  clockTampering(40),

  /// The position moved fast but the speed the platform measured stayed near
  /// zero. Spoofing apps that move a pin rarely fake Doppler speed.
  speedMismatch(35),

  /// The recent route is unnaturally regular: near-constant speed in a
  /// near-perfect straight line, as produced by joystick spoofers.
  syntheticMovement(25),

  /// The sample is older than [IntegrityConfig.maxSampleAge].
  staleSample(15),

  /// The exact same coordinates repeated many times; real GPS jitters.
  repeatedCoordinates(25),

  /// Accuracy is implausibly precise for consumer GPS.
  suspiciousAccuracy(20),

  /// Accuracy is too poor to trust the position.
  lowAccuracy(10),

  /// The device is rooted or jailbroken.
  rootedDevice(30),

  /// The app is running on an emulator or simulator.
  emulator(40),

  /// A hooking framework such as Frida or Xposed was detected.
  hookingFramework(50),

  /// A known fake-GPS app is installed.
  spoofingAppInstalled(30),

  /// A fake-GPS app is selected as the mock location app in developer
  /// options (Android), so it can feed positions right now.
  mockAppActive(55),

  /// Automatic date and time is turned off (Android), which lets the user set
  /// any clock time.
  autoTimeDisabled(10),

  /// A debugger is attached to the app.
  debuggerAttached(20),

  /// Developer options are enabled (weak signal on its own).
  developerMode(5);

  const IntegritySignal(this.defaultWeight);

  /// How much this signal adds to the risk score unless overridden in
  /// [IntegrityConfig.weights].
  final int defaultWeight;
}

/// Overall assessment of a report's risk score.
enum RiskLevel {
  /// Nothing or very little suspicious.
  low,

  /// Worth flagging for review.
  medium,

  /// Likely spoofed; consider blocking.
  high,
}

/// One suspicious finding with a human-readable explanation.
@immutable
class IntegrityFinding {
  /// Creates a finding.
  const IntegrityFinding(this.signal, this.message, this.weight);

  /// What was found.
  final IntegritySignal signal;

  /// Why it was flagged, suitable for logs and audit trails.
  final String message;

  /// How much this finding added to the risk score.
  final int weight;

  /// JSON form: signal name, weight and message.
  Map<String, Object?> toJson() =>
      {'signal': signal.name, 'weight': weight, 'message': message};

  @override
  String toString() => '${signal.name} (+$weight): $message';
}

/// The result of verifying one location sample.
@immutable
class IntegrityReport {
  /// Creates a report. Prefer [IntegrityReport.fromFindings].
  const IntegrityReport({
    required this.findings,
    required this.riskScore,
    required this.riskLevel,
    this.insideGeofence,
    this.device,
    this.sample,
    this.checkedAt,
  });

  /// Builds a report, summing finding weights into a 0–100 risk score.
  factory IntegrityReport.fromFindings(
    List<IntegrityFinding> findings, {
    IntegrityConfig config = const IntegrityConfig(),
    bool? insideGeofence,
    DeviceIntegrity? device,
    LocationSample? sample,
    DateTime? checkedAt,
  }) {
    final total = findings.fold<int>(0, (sum, f) => sum + f.weight);
    final score = math.min(100, math.max(0, total));
    return IntegrityReport(
      findings: List.unmodifiable(findings),
      riskScore: score,
      riskLevel: config.levelFor(score),
      insideGeofence: insideGeofence,
      device: device,
      sample: sample,
      checkedAt: checkedAt,
    );
  }

  /// Everything suspicious that was found.
  final List<IntegrityFinding> findings;

  /// Sum of finding weights, clamped to 0–100.
  final int riskScore;

  /// [riskScore] mapped to a level using the configured thresholds.
  final RiskLevel riskLevel;

  /// Whether the sample was inside the geofence, or `null` if none was given.
  /// Being outside is a business rule, not tampering, so it does not affect
  /// [riskScore].
  final bool? insideGeofence;

  /// Device check results, or `null` if device checks were skipped.
  final DeviceIntegrity? device;

  /// The sample that was verified, if known.
  final LocationSample? sample;

  /// When the check ran, by trusted time if it was synced. See
  /// [LocationIntegrity.syncTrustedTime].
  final DateTime? checkedAt;

  /// JSON form, suitable for audit logs and sending to a server with the
  /// check-in. Signals are written by name, so the format survives new
  /// signals being added. [schemaVersion] increases on breaking changes.
  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'riskScore': riskScore,
        'riskLevel': riskLevel.name,
        'trusted': isTrusted,
        if (insideGeofence != null) 'insideGeofence': insideGeofence,
        if (checkedAt != null)
          'checkedAt': checkedAt!.toUtc().toIso8601String(),
        if (sample != null) 'sample': sample!.toJson(),
        'findings': [for (final f in findings) f.toJson()],
        if (device != null) 'device': device!.toJson(),
      };

  /// Version of the [toJson] format.
  static const int schemaVersion = 1;

  /// `true` when [riskLevel] is [RiskLevel.low].
  bool get isTrusted => riskLevel == RiskLevel.low;

  /// Whether a finding for [signal] is present.
  bool has(IntegritySignal signal) => findings.any((f) => f.signal == signal);

  /// The reasons behind the score, most serious first. Empty when nothing
  /// was found.
  List<String> get reasons => [
        for (final f in [...findings]..sort((a, b) => b.weight - a.weight))
          f.message,
      ];

  /// A one-line description for logs, support screens or a supervisor
  /// dashboard, for example
  /// `High risk (85/100): Selected as mock location app: …; Device is rooted`.
  String get summary {
    final level = switch (riskLevel) {
      RiskLevel.low => 'Low risk',
      RiskLevel.medium => 'Medium risk',
      RiskLevel.high => 'High risk',
    };
    final why = reasons;
    return why.isEmpty
        ? '$level ($riskScore/100): no problems found'
        : '$level ($riskScore/100): ${why.join('; ')}';
  }

  @override
  String toString() => 'IntegrityReport(score: $riskScore, '
      'level: ${riskLevel.name}, insideGeofence: $insideGeofence, '
      'findings: $findings)';
}
