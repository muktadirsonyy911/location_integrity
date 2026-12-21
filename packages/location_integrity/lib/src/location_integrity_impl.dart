import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'attestation.dart';
import 'check_in.dart';
import 'config.dart';
import 'device_integrity.dart';
import 'geofence.dart';
import 'location_analyzer.dart';
import 'models.dart';
import 'native_checker.dart';
import 'report.dart';

/// Verifies location samples by combining movement analysis, geofencing and
/// native device checks into one [IntegrityReport].
///
/// Client-side checks can be bypassed by a determined attacker. Treat the
/// report as a strong signal, log it with the check-in, and make final
/// decisions on your server.
class LocationIntegrity {
  /// Creates a verifier.
  ///
  /// Pass [attestation] to have [checkIn] attest reports for your server.
  /// [nativeChecker], [attestationBridge] and [clock] exist for testing.
  LocationIntegrity({
    this.config = const IntegrityConfig(),
    this.attestation,
    NativeChecker? nativeChecker,
    AttestationBridge? attestationBridge,
    DateTime Function()? clock,
  })  : _attestationBridge = attestationBridge,
        _native = nativeChecker ?? const MethodChannelNativeChecker(),
        _clock = clock ?? DateTime.now,
        _analyzer = LocationAnalyzer(config: config);

  /// The configuration in use.
  final IntegrityConfig config;

  /// How [checkIn] gets challenges and registers devices, or `null` to send
  /// reports without attestation.
  final AttestationOptions? attestation;

  final AttestationBridge? _attestationBridge;
  ReportAttestor? _attestor;

  final NativeChecker _native;
  final DateTime Function() _clock;
  final LocationAnalyzer _analyzer;

  DeviceIntegrity? _cachedDevice;
  DateTime? _cachedAt;
  Duration? _trustedOffset;

  /// Records trusted time, normally from your server's response (for
  /// example its `Date` header), so later checks can detect a device clock
  /// that was changed by hand.
  ///
  /// Call it whenever you get fresh server time. If the device clock is more
  /// than [IntegrityConfig.maxClockSkew] off, reports include
  /// [IntegritySignal.clockTampering], and [IntegrityReport.checkedAt] uses
  /// the corrected time.
  void syncTrustedTime(DateTime trustedNow) {
    _trustedOffset = trustedNow.difference(_clock());
  }

  /// How far the device clock is behind trusted time (negative when ahead),
  /// or `null` before [syncTrustedTime] is called.
  Duration? get clockOffset => _trustedOffset;

  /// Runs the native device checks, reusing a recent result unless
  /// [forceRefresh] is `true`. Never throws: if the checks cannot run, the
  /// result has `available == false`.
  Future<DeviceIntegrity> checkDevice({bool forceRefresh = false}) async {
    final now = _clock();
    final cached = _cachedDevice;
    final cachedAt = _cachedAt;
    if (!forceRefresh &&
        cached != null &&
        cachedAt != null &&
        now.difference(cachedAt) < config.deviceCheckCacheDuration) {
      return cached;
    }

    DeviceIntegrity result;
    try {
      result =
          await _native.checkDevice(spoofingPackages: config.spoofingPackages);
    } on MissingPluginException {
      result = DeviceIntegrity.unavailable;
    } on PlatformException catch (e) {
      result = DeviceIntegrity(
        available: false,
        details: ['Native check failed: ${e.message ?? e.code}'],
      );
    }
    _cachedDevice = result;
    _cachedAt = now;
    return result;
  }

  /// Verifies [sample].
  ///
  /// Pass a [geofence] to also report whether the sample is inside it. Set
  /// [includeDeviceChecks] to `false` to skip the native checks.
  Future<IntegrityReport> verify(
    LocationSample sample, {
    Geofence? geofence,
    bool includeDeviceChecks = true,
  }) async {
    final deviceNow = _clock();
    final findings = _analyzer.analyze(sample, now: deviceNow);

    final offset = _trustedOffset;
    final alreadyFlagged =
        findings.any((f) => f.signal == IntegritySignal.clockTampering);
    if (offset != null &&
        offset.abs() > config.maxClockSkew &&
        !alreadyFlagged) {
      final minutes = (offset.inSeconds.abs() / 60).toStringAsFixed(1);
      findings.add(IntegrityFinding(
          IntegritySignal.clockTampering,
          'Device clock is $minutes min '
          '${offset.isNegative ? 'ahead of' : 'behind'} trusted server time',
          config.weightOf(IntegritySignal.clockTampering)));
    }

    DeviceIntegrity? device;
    if (includeDeviceChecks) {
      device = await checkDevice();
      findings.addAll(device.toFindings(config));
    }

    bool? inside;
    if (geofence != null) {
      final tolerance =
          math.min(sample.accuracy ?? 0, config.maxGeofenceToleranceMeters);
      inside = geofence.contains(sample.coordinate, toleranceMeters: tolerance);
    }

    return IntegrityReport.fromFindings(
      findings,
      config: config,
      insideGeofence: inside,
      device: device,
      sample: sample,
      checkedAt: offset == null ? deviceNow : deviceNow.add(offset),
    );
  }

  /// Verifies [sample] and, if [attestation] is configured, attests the
  /// report. This is the one call most apps need:
  ///
  /// ```dart
  /// final checkIn = await integrity.checkIn(sample, geofence: office);
  /// await api.submitCheckIn(checkIn.toJson());
  /// ```
  ///
  /// On iOS it registers the device with your server the first time.
  /// If attestation is not possible (no Play services, old iPhone,
  /// simulator, temporary outage), the report is still returned, unattested,
  /// with the reason in [CheckIn.attestationError]; your server decides what
  /// to do with it.
  ///
  /// Errors thrown by your [AttestationOptions] callbacks (for example a
  /// network failure) are passed through.
  Future<CheckIn> checkIn(LocationSample sample, {Geofence? geofence}) async {
    final report = await verify(sample, geofence: geofence);
    final options = attestation;
    if (options == null) return CheckIn(report: report);

    final attestor = _attestor ??= ReportAttestor(
      cloudProjectNumber: options.cloudProjectNumber,
      bridge: _attestationBridge,
    );
    try {
      if (await attestor.needsRegistration()) {
        final register = options.registerDevice;
        if (register == null) {
          throw const AttestationException(AttestationErrorCode.notRegistered,
              'AttestationOptions.registerDevice is required on iOS');
        }
        final registration = await attestor.registerDevice(
            challenge: await options.getChallenge());
        try {
          await register(registration.toJson());
        } catch (_) {
          await attestor.reset(); // the server refused or never got it
          rethrow;
        }
      }
      final attested =
          await attestor.attest(report, nonce: await options.getChallenge());
      return CheckIn(report: report, attestation: attested);
    } on AttestationException catch (e) {
      return CheckIn(report: report, attestationError: e);
    }
  }

  /// Clears the movement history and cached device result, for example on
  /// sign-out.
  ///
  /// The trusted time offset is kept.
  void reset() {
    _analyzer.reset();
    _cachedDevice = null;
    _cachedAt = null;
  }
}
