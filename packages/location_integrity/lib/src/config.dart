import 'report.dart';

/// Packages of common fake-GPS apps checked on Android by default.
///
/// All were listed on Google Play as fake-GPS or mock-location apps in
/// December 2026. Apps come and go, so extend the list for your market. On Android 11+ any package you add here must also be
/// declared in your app's `<queries>` manifest element; the defaults are
/// already declared by this plugin's manifest.
const List<String> defaultSpoofingPackages = [
  'com.lexa.fakegps',
  'com.incorporateapps.fakegps.fre',
  'com.theappninjas.fakegpsjoystick',
  'com.blogspot.newapphorizons.fakegps',
  'com.hopefactory2021.fakegpslocation',
  'com.just4funtools.fakegpslocationprofessional',
  'fake.gps.location.emulator',
  'com.mobile.fakelocation',
  'com.androidsc.fakegpsgo.pro',
  'com.rosteam.gpsemulator',
  'com.ninja.toolkit.pulse.fake.gps.pro',
];

/// Tuning for [LocationIntegrity] and [LocationAnalyzer].
class IntegrityConfig {
  /// Creates a configuration. All values have sensible defaults for
  /// attendance and field-sales apps.
  const IntegrityConfig({
    this.maxSpeedKmh = 300,
    this.minImpossibleTravelMeters = 250,
    this.maxAcceptableAccuracyMeters = 100,
    this.minPlausibleAccuracyMeters = 1,
    this.repeatedCoordinateCount = 5,
    this.maxSampleAge = const Duration(minutes: 2),
    this.historySize = 20,
    this.maxGeofenceToleranceMeters = 25,
    this.mediumRiskThreshold = 30,
    this.highRiskThreshold = 60,
    this.weights = const {},
    this.spoofingPackages = defaultSpoofingPackages,
    this.deviceCheckCacheDuration = const Duration(minutes: 5),
    this.maxClockSkew = const Duration(minutes: 2),
    this.speedMismatchMinKmh = 30,
    this.speedMismatchRatio = 0.25,
    this.syntheticWindow = 6,
    this.syntheticMaxSpeedVariation = 0.01,
    this.syntheticMaxBearingDeviation = 0.5,
  });

  /// Travel faster than this between two samples is flagged as
  /// [IntegritySignal.impossibleSpeed]. GPS uncertainty is subtracted first.
  final double maxSpeedKmh;

  /// [IntegritySignal.impossibleSpeed] needs at least this much movement
  /// (after subtracting GPS uncertainty). Real GPS sometimes jumps 100–250 m
  /// within one second; spoofed teleports are usually far larger. Chosen by
  /// replaying 16,500 real recorded fixes, where every impossible-speed hit
  /// was such a short jump.
  final double minImpossibleTravelMeters;

  /// Samples less accurate than this are flagged as
  /// [IntegritySignal.lowAccuracy].
  final double maxAcceptableAccuracyMeters;

  /// Samples claiming accuracy at or below this are flagged as
  /// [IntegritySignal.suspiciousAccuracy]; many mock apps report 0–1 m.
  final double minPlausibleAccuracyMeters;

  /// This many consecutive identical coordinates are flagged as
  /// [IntegritySignal.repeatedCoordinates]. Set to 0 to disable.
  final int repeatedCoordinateCount;

  /// Samples older than this are flagged as [IntegritySignal.staleSample].
  final Duration maxSampleAge;

  /// How many previous samples the analyzer keeps.
  final int historySize;

  /// Up to this much GPS error (taken from the sample's accuracy) is forgiven
  /// when checking a geofence.
  final double maxGeofenceToleranceMeters;

  /// Scores at or above this are [RiskLevel.medium].
  final int mediumRiskThreshold;

  /// Scores at or above this are [RiskLevel.high].
  final int highRiskThreshold;

  /// Overrides for [IntegritySignal.defaultWeight].
  final Map<IntegritySignal, int> weights;

  /// Android package names of fake-GPS apps to look for.
  final List<String> spoofingPackages;

  /// How long a device check result is reused before running again.
  final Duration deviceCheckCacheDuration;

  /// A fix timestamped further than this in the future, or a device clock
  /// this far from trusted server time, is flagged as
  /// [IntegritySignal.clockTampering].
  final Duration maxClockSkew;

  /// [IntegritySignal.speedMismatch] is only checked when the position moved
  /// at least this fast (after subtracting GPS uncertainty).
  final double speedMismatchMinKmh;

  /// [IntegritySignal.speedMismatch] is flagged when the fastest measured
  /// speed of the two fixes is below this fraction of the computed speed.
  final double speedMismatchRatio;

  /// How many consecutive moving samples [IntegritySignal.syntheticMovement]
  /// examines. Set to 0 to disable.
  final int syntheticWindow;

  /// Largest coefficient of variation of segment speeds (standard deviation
  /// divided by mean) still treated as synthetic. Real GPS is noisier.
  final double syntheticMaxSpeedVariation;

  /// Largest change of heading, in degrees, between consecutive segments still
  /// treated as synthetic.
  final double syntheticMaxBearingDeviation;

  /// The weight used for [signal].
  int weightOf(IntegritySignal signal) =>
      weights[signal] ?? signal.defaultWeight;

  /// The risk level for a [score].
  RiskLevel levelFor(int score) {
    if (score >= highRiskThreshold) return RiskLevel.high;
    if (score >= mediumRiskThreshold) return RiskLevel.medium;
    return RiskLevel.low;
  }
}
