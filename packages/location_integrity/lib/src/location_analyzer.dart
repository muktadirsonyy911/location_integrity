import 'dart:math' as math;

import 'config.dart';
import 'geo_math.dart';
import 'models.dart';
import 'report.dart';

/// Pure-Dart analysis of a stream of location samples.
///
/// Keeps a short history so it can compare each sample with the previous
/// ones. Use one analyzer per user session and call [reset] on sign-out.
class LocationAnalyzer {
  /// Creates an analyzer with [config].
  LocationAnalyzer({this.config = const IntegrityConfig()});

  /// The configuration in use.
  final IntegrityConfig config;

  final List<LocationSample> _history = [];

  /// Samples accepted so far, oldest first.
  List<LocationSample> get history => List.unmodifiable(_history);

  /// Analyzes [sample] against the history and records it.
  ///
  /// [now] defaults to `DateTime.now()` and exists for testing.
  List<IntegrityFinding> analyze(LocationSample sample, {DateTime? now}) {
    final findings = <IntegrityFinding>[];
    void add(IntegritySignal signal, String message) => findings
        .add(IntegrityFinding(signal, message, config.weightOf(signal)));

    if (sample.isMocked == true) {
      add(IntegritySignal.mockLocation,
          'The platform flagged this fix as a mock location');
    }

    final accuracy = sample.accuracy;
    if (accuracy != null) {
      if (accuracy <= config.minPlausibleAccuracyMeters) {
        add(
            IntegritySignal.suspiciousAccuracy,
            'Accuracy of ${accuracy.toStringAsFixed(1)} m is implausibly '
            'precise for consumer GPS');
      } else if (accuracy > config.maxAcceptableAccuracyMeters) {
        add(
            IntegritySignal.lowAccuracy,
            'Accuracy of ${accuracy.toStringAsFixed(0)} m exceeds the '
            '${config.maxAcceptableAccuracyMeters.toStringAsFixed(0)} m limit');
      }
    }

    final age = (now ?? DateTime.now()).difference(sample.timestamp);
    if (age > config.maxSampleAge) {
      add(IntegritySignal.staleSample, 'Fix is ${age.inSeconds} s old');
    } else if (-age > config.maxClockSkew) {
      // GNSS fixes carry satellite time. A fix "from the future" means the
      // device clock is behind real time, typically set back by hand.
      add(
          IntegritySignal.clockTampering,
          'Fix is timestamped ${(-age).inSeconds} s ahead of the device '
          'clock; the clock may have been set back');
    }

    var acceptIntoHistory = true;
    final previous = _history.isEmpty ? null : _history.last;
    if (previous != null) {
      final elapsed = sample.timestamp.difference(previous.timestamp);
      if (elapsed.isNegative) {
        acceptIntoHistory = false;
        add(IntegritySignal.timeTravel,
            'Fix is ${(-elapsed).inSeconds} s older than the previous fix');
      } else if (elapsed > Duration.zero) {
        final speedKmh = _speedKmh(previous, sample, elapsed);
        final moved = _effectiveMeters(previous, sample);
        if (speedKmh > config.maxSpeedKmh &&
            moved >= config.minImpossibleTravelMeters) {
          add(
              IntegritySignal.impossibleSpeed,
              'Moved at ${speedKmh.toStringAsFixed(0)} km/h since the previous '
              'fix (limit ${config.maxSpeedKmh.toStringAsFixed(0)} km/h)');
        }
        _checkSpeedMismatch(previous, sample, speedKmh, add);
      }
    }

    if (config.repeatedCoordinateCount > 0) {
      var identical = 1;
      for (var i = _history.length - 1; i >= 0; i--) {
        final h = _history[i];
        if (h.latitude != sample.latitude || h.longitude != sample.longitude) {
          break;
        }
        identical++;
      }
      if (identical >= config.repeatedCoordinateCount) {
        add(IntegritySignal.repeatedCoordinates,
            'Exact same coordinates reported $identical times in a row');
      }
    }

    if (acceptIntoHistory) {
      _history.add(sample);
      while (_history.length > config.historySize) {
        _history.removeAt(0);
      }
      _checkSyntheticMovement(add);
    }
    return findings;
  }

  /// Flags movement that the platform's own speed measurement does not
  /// confirm. Needs [LocationSample.speed] on both samples.
  void _checkSpeedMismatch(
    LocationSample previous,
    LocationSample sample,
    double computedKmh,
    void Function(IntegritySignal, String) add,
  ) {
    final before = previous.speed;
    final after = sample.speed;
    if (before == null || after == null) return;
    if (computedKmh < config.speedMismatchMinKmh) return;
    final measuredKmh = math.max(before, after) * 3.6;
    if (measuredKmh < computedKmh * config.speedMismatchRatio) {
      add(
          IntegritySignal.speedMismatch,
          'Position moved at ${computedKmh.toStringAsFixed(0)} km/h but the '
          'measured speed was only ${measuredKmh.toStringAsFixed(1)} km/h');
    }
  }

  /// Flags a recent route with near-constant speed along a near-perfect
  /// straight line. Real GPS jitters in both speed and heading.
  void _checkSyntheticMovement(void Function(IntegritySignal, String) add) {
    final window = config.syntheticWindow;
    if (window < 4 || _history.length < window) return;
    final points = _history.sublist(_history.length - window);

    final speeds = <double>[];
    final bearings = <double>[];
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final ms = b.timestamp.difference(a.timestamp).inMilliseconds;
      if (ms <= 0) return;
      final speed = haversineMeters(a.coordinate, b.coordinate) / ms * 1000;
      // Only judge real movement; standing still is covered elsewhere.
      if (speed < _minMovingSpeedMs) return;
      speeds.add(speed);
      bearings.add(bearingDegrees(a.coordinate, b.coordinate));
    }

    final mean = speeds.reduce((a, b) => a + b) / speeds.length;
    final variance =
        speeds.map((s) => (s - mean) * (s - mean)).reduce((a, b) => a + b) /
            speeds.length;
    final variation = math.sqrt(variance) / mean;

    var maxTurn = 0.0;
    for (var i = 1; i < bearings.length; i++) {
      final turn = ((bearings[i] - bearings[i - 1] + 540) % 360) - 180;
      maxTurn = math.max(maxTurn, turn.abs());
    }

    if (variation <= config.syntheticMaxSpeedVariation &&
        maxTurn <= config.syntheticMaxBearingDeviation) {
      add(
          IntegritySignal.syntheticMovement,
          'Last ${speeds.length} segments moved at a constant '
          '${(mean * 3.6).toStringAsFixed(1)} km/h '
          '(±${(variation * 100).toStringAsFixed(2)}%) in a straight line '
          '(max turn ${maxTurn.toStringAsFixed(2)}°)');
    }
  }

  /// About 7 km/h: slower segments are dominated by GPS noise.
  static const double _minMovingSpeedMs = 2;

  /// Speed between two samples after subtracting both accuracy radii, so
  /// ordinary GPS drift does not look like fast travel.
  double _speedKmh(LocationSample a, LocationSample b, Duration elapsed) =>
      // meters per millisecond × 3600 = km/h
      _effectiveMeters(a, b) / elapsed.inMilliseconds * 3600;

  /// Distance between two samples minus both accuracy radii.
  double _effectiveMeters(LocationSample a, LocationSample b) {
    final distance = haversineMeters(a.coordinate, b.coordinate);
    final uncertainty = (a.accuracy ?? 0) + (b.accuracy ?? 0);
    return math.max(0.0, distance - uncertainty);
  }

  /// Clears the history, for example on sign-out.
  void reset() => _history.clear();
}
