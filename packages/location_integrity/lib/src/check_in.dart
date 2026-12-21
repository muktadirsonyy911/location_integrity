import 'package:flutter/foundation.dart';

import 'attestation.dart';
import 'report.dart';

/// How `LocationIntegrity.checkIn` talks to your server to attest reports.
///
/// You only supply the network calls; the package does the rest (device
/// registration on iOS, nonces, Play Integrity / App Attest).
///
/// ```dart
/// AttestationOptions(
///   cloudProjectNumber: 123456789012,                  // Android
///   getChallenge: () => api.getChallenge(),            // GET /attest/challenge
///   registerDevice: (body) => api.registerDevice(body) // POST /attest/register
/// )
/// ```
@immutable
class AttestationOptions {
  /// Creates the options.
  const AttestationOptions({
    required this.getChallenge,
    this.registerDevice,
    this.cloudProjectNumber,
  });

  /// Fetches a fresh single-use challenge from your server.
  final Future<String> Function() getChallenge;

  /// Sends a one-time device registration to your server (iOS only). Throw
  /// if the server refuses it; the key is then discarded and a new one is
  /// tried on the next check-in.
  final Future<void> Function(Map<String, Object?> registration)?
      registerDevice;

  /// Your Google Cloud project number (Android only).
  final int? cloudProjectNumber;
}

/// The result of `LocationIntegrity.checkIn`: the report, attested when
/// possible. Send [toJson] to your server.
@immutable
class CheckIn {
  /// Creates a check-in result.
  const CheckIn(
      {required this.report, this.attestation, this.attestationError});

  /// The integrity report for the sample.
  final IntegrityReport report;

  /// The attestation, or `null` if the report could not be attested.
  final AttestedReport? attestation;

  /// Why the report is not attested, or `null` when it is, or when
  /// attestation is not configured.
  final AttestationException? attestationError;

  /// Whether the report carries a platform attestation.
  bool get isAttested => attestation != null;

  /// The body to send to your server. `location_integrity_server` accepts
  /// both forms:
  ///
  /// * attested: `AttestedReport.toJson()`
  /// * not attested: `{"platform": "none", "reason": ..., "report": {...}}`
  Map<String, Object?> toJson() =>
      attestation?.toJson() ??
      {
        'platform': 'none',
        'reason': attestationError?.code.name ?? 'notConfigured',
        'report': report.toJson(),
      };

  @override
  String toString() => 'CheckIn(attested: $isAttested, ${report.summary})';
}
