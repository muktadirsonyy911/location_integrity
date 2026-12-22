import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'app_attest/app_attest_verifier.dart';
import 'history.dart';
import 'play_integrity.dart';
import 'report.dart';
import 'stores.dart';

/// What to do with a check-in.
enum Decision {
  /// Accept it.
  accept,

  /// Accept it but flag it for a person to review.
  review,

  /// Reject it.
  reject;

  /// The stricter of this and [other].
  Decision max(Decision other) => index >= other.index ? this : other;
}

/// Maps verification outcomes to [Decision]s. Override any field to match
/// your business rules.
class DecisionPolicy {
  /// Creates a policy. The defaults follow `doc/attestation.md`.
  const DecisionPolicy({
    this.lowRisk = Decision.accept,
    this.mediumRisk = Decision.review,
    this.highRisk = Decision.reject,
    this.inconsistentReport = Decision.reject,
    this.outsideGeofence,
    this.unattested = Decision.review,
    this.serverFinding = Decision.review,
  });

  /// Decisions by the app's `riskLevel`.
  final Decision lowRisk, mediumRisk, highRisk;

  /// When `riskScore` does not equal the sum of the findings' weights.
  final Decision inconsistentReport;

  /// When the sample was outside the geofence. `null` ignores it, because
  /// that is usually a business rule rather than fraud.
  final Decision? outsideGeofence;

  /// For reports sent without attestation (device has no Play Integrity or
  /// App Attest), via [CheckInVerifier.verifyUnattested].
  final Decision unattested;

  /// When the server's own checks find a problem: impossible travel since
  /// the user's previous check-in, or a fix that is stale or in the future
  /// by server time.
  final Decision serverFinding;

  /// The decision for a report whose attestation (if any) was valid.
  Decision forReport(SubmittedReport report) {
    var decision = switch (report.riskLevel) {
      'low' => lowRisk,
      'medium' => mediumRisk,
      _ => highRisk,
    };
    if (!report.isConsistent) decision = decision.max(inconsistentReport);
    final outside = outsideGeofence;
    if (outside != null && report.insideGeofence == false) {
      decision = decision.max(outside);
    }
    return decision;
  }
}

/// The outcome of verifying a check-in.
class CheckInResult {
  /// Creates a result.
  const CheckInResult({
    required this.decision,
    required this.attested,
    required this.problems,
    this.platform,
    this.report,
    this.nonce,
    this.playIntegrity,
    this.serverFindings = const [],
  });

  /// What to do with the check-in.
  final Decision decision;

  /// Whether the attestation was present and valid.
  final bool attested;

  /// Why the check-in was rejected or flagged; empty when it is clean.
  final List<String> problems;

  /// `playIntegrity`, `appAttest`, or `null` when unattested or unreadable.
  final String? platform;

  /// The parsed report, if the payload could be read.
  final SubmittedReport? report;

  /// The nonce the payload carried.
  final String? nonce;

  /// The full Play Integrity verdict, on Android.
  final PlayIntegrityVerdict? playIntegrity;

  /// Problems found by the server's own checks (see [ServerChecks]). Also
  /// included in [problems].
  final List<String> serverFindings;

  /// JSON form for your logs or API response. Avoid sending [problems] to
  /// clients verbatim: they help an attacker tune their spoofing.
  Map<String, Object?> toJson() => {
    'decision': decision.name,
    'attested': attested,
    if (platform != null) 'platform': platform,
    'problems': problems,
    if (report != null) 'riskScore': report!.riskScore,
    if (report != null) 'riskLevel': report!.riskLevel,
  };
}

/// The outcome of an App Attest device registration.
class RegistrationResult {
  /// Creates a result.
  const RegistrationResult({required this.accepted, this.key, this.problem});

  /// Whether the key was verified and stored.
  final bool accepted;

  /// The stored key, when accepted.
  final AppAttestKey? key;

  /// Why it was refused.
  final String? problem;
}

/// Verifies check-ins from the `location_integrity` Flutter package.
///
/// ```dart
/// final verifier = CheckInVerifier(
///   nonces: InMemoryNonceStore(),
///   keys: InMemoryAppAttestKeyStore(),
///   playIntegrity: PlayIntegrityVerifier(packageName: 'com.example.app',
///       client: authorizedClient),
///   appAttest: AppAttestVerifier(teamId: 'ABCDE12345',
///       bundleId: 'com.example.app', rootCertificatePem: appleRootPem),
/// );
///
/// // GET /attest/challenge
/// final nonce = await verifier.issueChallenge(subject: userId);
///
/// // POST /checkin
/// final result = await verifier.verifyCheckIn(body, subject: userId);
/// if (result.decision == Decision.reject) { ... }
/// ```
class CheckInVerifier {
  /// Creates a verifier. Pass [playIntegrity] to accept Android check-ins
  /// and [appAttest] with [keys] to accept iOS check-ins.
  CheckInVerifier({
    required this.nonces,
    this.playIntegrity,
    this.appAttest,
    this.keys,
    this.history,
    this.serverChecks = const ServerChecks(),
    this.policy = const DecisionPolicy(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       assert(
         appAttest == null || keys != null,
         'App Attest needs an AppAttestKeyStore',
       );

  /// Issues and consumes challenges.
  final NonceStore nonces;

  /// Android verification, or `null` to refuse Android check-ins.
  final PlayIntegrityVerifier? playIntegrity;

  /// iOS verification, or `null` to refuse iOS check-ins.
  final AppAttestVerifier? appAttest;

  /// Registered App Attest keys.
  final AppAttestKeyStore? keys;

  /// Each user's latest check-in, for impossible travel across check-ins
  /// and devices. `null` skips that check.
  final CheckInHistoryStore? history;

  /// The server-side checks to run.
  final ServerChecks serverChecks;

  /// How outcomes map to decisions.
  final DecisionPolicy policy;

  final DateTime Function() _clock;

  /// Issues a challenge for a check-in or device registration.
  Future<String> issueChallenge({String? subject}) =>
      nonces.issue(subject: subject);

  /// Verifies a `DeviceRegistration.toJson()` body and stores the key.
  Future<RegistrationResult> registerDevice(
    Map<String, Object?> body, {
    String? subject,
  }) async {
    final verifier = appAttest;
    final store = keys;
    if (verifier == null || store == null) {
      return const RegistrationResult(
        accepted: false,
        problem: 'App Attest is not configured',
      );
    }
    if (body case {
      'platform': 'appAttest',
      'keyId': final String keyId,
      'attestation': final String attestation,
      'challenge': final String challenge,
    }) {
      if (!await nonces.consume(challenge, subject: subject)) {
        return const RegistrationResult(
          accepted: false,
          problem: 'Challenge is unknown, used or expired',
        );
      }
      try {
        final key = verifier.verifyAttestation(
          keyId: keyId,
          attestation: attestation,
          challenge: challenge,
        );
        await store.save(key, subject: subject);
        return RegistrationResult(accepted: true, key: key);
      } on AppAttestException catch (e) {
        return RegistrationResult(accepted: false, problem: e.message);
      }
    }
    return const RegistrationResult(
      accepted: false,
      problem: 'Malformed registration body',
    );
  }

  /// Verifies a check-in body: `CheckIn.toJson()` or `AttestedReport.toJson()`
  /// from the Flutter package.
  ///
  /// Unattested bodies (`"platform": "none"`) are decided by
  /// [DecisionPolicy.unattested]. Set it to [Decision.reject] if every
  /// check-in must be attested.
  ///
  /// Never throws for bad input: problems are reported in the result. It
  /// may throw [PlayIntegrityException] when Google's API cannot be reached,
  /// which you should treat as a temporary server error, not as fraud.
  Future<CheckInResult> verifyCheckIn(
    Map<String, Object?> body, {
    String? subject,
  }) async {
    CheckInResult reject(
      String problem, {
      String? platform,
      SubmittedReport? report,
      String? nonce,
    }) => CheckInResult(
      decision: Decision.reject,
      attested: false,
      problems: [problem],
      platform: platform,
      report: report,
      nonce: nonce,
    );

    final platform = body['platform'];

    // Sent by `CheckIn.toJson()` when the device could not attest.
    if (platform == 'none') {
      final report = body['report'];
      if (report is! Map<String, Object?>) {
        return reject('Malformed unattested check-in');
      }
      final result = verifyUnattested(report);
      final parsed = result.report;
      if (parsed == null) return result;
      final reason = body['reason'];
      return _withServerChecks(
        CheckInResult(
          decision: result.decision,
          attested: false,
          problems: [
            reason is String
                ? 'Report is not attested ($reason)'
                : 'Report is not attested',
            ...result.problems.skip(1),
          ],
          report: parsed,
        ),
        subject: subject,
      );
    }

    final payload = body['payload'];
    final requestHash = body['requestHash'];
    final token = body['token'];
    if (platform is! String ||
        payload is! String ||
        requestHash is! String ||
        token is! String) {
      return reject('Malformed check-in body');
    }

    // 1. Read the payload.
    final String nonce;
    final SubmittedReport report;
    try {
      final decoded = jsonDecode(payload);
      if (decoded case {
        'nonce': final String n,
        'report': final Map<String, Object?> r,
      }) {
        nonce = n;
        report = SubmittedReport.fromJson(r);
      } else {
        return reject(
          'Payload must contain nonce and report',
          platform: platform,
        );
      }
    } on FormatException catch (e) {
      return reject('Malformed payload: ${e.message}', platform: platform);
    }

    // 2. Single-use nonce. Consumed before any other check, so a failed
    // attempt cannot be retried with the same nonce.
    if (!await nonces.consume(nonce, subject: subject)) {
      return reject(
        'Nonce is unknown, used or expired',
        platform: platform,
        report: report,
        nonce: nonce,
      );
    }

    // 3. The hash the app attested must be the hash of this payload.
    final payloadBytes = utf8.encode(payload);
    final digest = sha256.convert(payloadBytes).bytes;
    final expectedHash = base64Url.encode(digest).replaceAll('=', '');
    if (requestHash != expectedHash) {
      return reject(
        'requestHash does not match the payload',
        platform: platform,
        report: report,
        nonce: nonce,
      );
    }

    // 4. Platform attestation.
    PlayIntegrityVerdict? verdict;
    switch (platform) {
      case 'playIntegrity':
        final verifier = playIntegrity;
        if (verifier == null) {
          return reject(
            'Play Integrity is not configured',
            platform: platform,
            report: report,
            nonce: nonce,
          );
        }
        verdict = await verifier.verify(
          token: token,
          expectedRequestHash: expectedHash,
        );
        if (!verdict.isValid) {
          return CheckInResult(
            decision: Decision.reject,
            attested: false,
            problems: verdict.failures,
            platform: platform,
            report: report,
            nonce: nonce,
            playIntegrity: verdict,
          );
        }

      case 'appAttest':
        final problem = await _verifyAssertion(
          body['keyId'],
          token,
          payloadBytes,
          subject: subject,
        );
        if (problem != null) {
          return reject(
            problem,
            platform: platform,
            report: report,
            nonce: nonce,
          );
        }

      default:
        return reject(
          'Unknown platform $platform',
          report: report,
          nonce: nonce,
        );
    }

    // 5. Attestation passed: decide on the report's content, then run the
    // server's own checks.
    return _withServerChecks(
      CheckInResult(
        decision: policy.forReport(report),
        attested: true,
        problems: _reportProblems(report),
        platform: platform,
        report: report,
        nonce: nonce,
        playIntegrity: verdict,
      ),
      subject: subject,
    );
  }

  /// Adds [ServerChecks] findings to [result] and records the check-in in
  /// [history] unless it is rejected.
  Future<CheckInResult> _withServerChecks(
    CheckInResult result, {
    String? subject,
  }) async {
    final sample = result.report?.sample;
    if (sample == null) return result;
    final store = history;
    final previous = store != null && subject != null
        ? await store.latest(subject)
        : null;
    final findings = serverChecks.evaluate(
      sample,
      now: _clock(),
      previous: previous,
    );
    final decision = findings.isEmpty
        ? result.decision
        : result.decision.max(policy.serverFinding);
    if (store != null && subject != null && decision != Decision.reject) {
      await store.save(subject, CheckInRecord.fromSample(sample));
    }
    return CheckInResult(
      decision: decision,
      attested: result.attested,
      problems: [...findings, ...result.problems],
      platform: result.platform,
      report: result.report,
      nonce: result.nonce,
      playIntegrity: result.playIntegrity,
      serverFindings: findings,
    );
  }

  /// Evaluates a plain `IntegrityReport.toJson()` from a device without
  /// attestation. The result is never stricter than [DecisionPolicy.forReport]
  /// and never looser than [DecisionPolicy.unattested].
  CheckInResult verifyUnattested(Map<String, Object?> reportJson) {
    final SubmittedReport report;
    try {
      report = SubmittedReport.fromJson(reportJson);
    } on FormatException catch (e) {
      return CheckInResult(
        decision: Decision.reject,
        attested: false,
        problems: ['Malformed report: ${e.message}'],
      );
    }
    return CheckInResult(
      decision: policy.forReport(report).max(policy.unattested),
      attested: false,
      problems: ['Report is not attested', ..._reportProblems(report)],
      report: report,
    );
  }

  Future<String?> _verifyAssertion(
    Object? keyId,
    String assertion,
    List<int> payloadBytes, {
    String? subject,
  }) async {
    final verifier = appAttest;
    final store = keys;
    if (verifier == null || store == null) {
      return 'App Attest is not configured';
    }
    if (keyId is! String) return 'keyId is missing';
    final entry = await store.find(keyId);
    if (entry == null) return 'Unknown App Attest key';
    if (entry.subject != subject) return 'Key belongs to another user';
    final previous = entry.key.signCount;
    try {
      final next = verifier.verifyAssertion(
        key: entry.key,
        assertion: assertion,
        clientData: payloadBytes,
      );
      if (!await store.updateCounter(
        keyId,
        expected: previous,
        newCount: next,
      )) {
        return 'Concurrent use of the same counter (possible replay)';
      }
      return null;
    } on AppAttestException catch (e) {
      return e.message;
    }
  }

  static List<String> _reportProblems(SubmittedReport report) => [
    if (!report.isConsistent)
      'riskScore does not match the sum of finding weights',
    for (final f in report.findings) '${f.signal}: ${f.message}',
  ];
}
