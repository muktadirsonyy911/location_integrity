import 'dart:math' as math;

/// One finding from the app's report.
class SubmittedFinding {
  /// Creates a finding.
  const SubmittedFinding(this.signal, this.weight, this.message);

  /// Signal name, for example `impossibleSpeed`.
  final String signal;

  /// Weight it added to the risk score.
  final int weight;

  /// The app's explanation.
  final String message;
}

/// The location sample the app verified.
class SubmittedSample {
  /// Creates a sample.
  const SubmittedSample({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.accuracy,
    this.speed,
    this.isMocked,
  });

  /// Latitude and longitude in decimal degrees.
  final double latitude, longitude;

  /// When the fix was taken.
  final DateTime timestamp;

  /// Horizontal accuracy in meters, speed in m/s, and the mock flag.
  final double? accuracy, speed;

  /// The platform's mock-location flag, if known.
  final bool? isMocked;
}

/// A typed view of the `report` the app submitted (`IntegrityReport.toJson`
/// from the `location_integrity` Flutter package, schema version 1).
class SubmittedReport {
  SubmittedReport._({
    required this.schemaVersion,
    required this.riskScore,
    required this.riskLevel,
    required this.findings,
    required this.json,
    this.insideGeofence,
    this.checkedAt,
    this.sample,
    this.device,
  });

  /// Parses a report map. Throws [FormatException] if it is malformed or
  /// uses an unsupported schema.
  factory SubmittedReport.fromJson(Map<String, Object?> json) {
    T field<T>(String name) {
      final v = json[name];
      if (v is T) return v;
      throw FormatException('report.$name is missing or has the wrong type');
    }

    final version = field<int>('schemaVersion');
    if (version > supportedSchemaVersion) {
      throw FormatException('Unsupported report schemaVersion $version');
    }
    final findings = [
      for (final f in field<List<Object?>>('findings'))
        if (f case {
          'signal': final String s,
          'weight': final int w,
          'message': final String m,
        })
          SubmittedFinding(s, w, m)
        else
          throw const FormatException('Malformed finding'),
    ];
    final sampleJson = json['sample'];
    SubmittedSample? sample;
    if (sampleJson is Map<String, Object?>) {
      sample = SubmittedSample(
        latitude: (sampleJson['lat']! as num).toDouble(),
        longitude: (sampleJson['lng']! as num).toDouble(),
        timestamp: DateTime.parse(sampleJson['timestamp']! as String),
        accuracy: (sampleJson['accuracy'] as num?)?.toDouble(),
        speed: (sampleJson['speed'] as num?)?.toDouble(),
        isMocked: sampleJson['isMocked'] as bool?,
      );
    }
    final checkedAt = json['checkedAt'];
    return SubmittedReport._(
      schemaVersion: version,
      riskScore: field<int>('riskScore'),
      riskLevel: field<String>('riskLevel'),
      findings: findings,
      insideGeofence: json['insideGeofence'] as bool?,
      checkedAt: checkedAt is String ? DateTime.parse(checkedAt) : null,
      sample: sample,
      device: json['device'] as Map<String, Object?>?,
      json: json,
    );
  }

  /// The newest report schema this package understands.
  static const int supportedSchemaVersion = 1;

  /// Report schema version.
  final int schemaVersion;

  /// 0–100 risk score computed by the app.
  final int riskScore;

  /// `low`, `medium` or `high`.
  final String riskLevel;

  /// What the app found.
  final List<SubmittedFinding> findings;

  /// Whether the sample was inside the geofence, if one was checked.
  final bool? insideGeofence;

  /// When the app ran the check.
  final DateTime? checkedAt;

  /// The verified location.
  final SubmittedSample? sample;

  /// Raw device check results.
  final Map<String, Object?>? device;

  /// The report exactly as submitted, for storage.
  final Map<String, Object?> json;

  /// Whether a finding for [signal] is present.
  bool has(String signal) => findings.any((f) => f.signal == signal);

  /// Whether [riskScore] equals the clamped sum of the finding weights. A
  /// mismatch means the report was assembled by hand.
  bool get isConsistent =>
      riskScore ==
      math.min(100, math.max(0, findings.fold(0, (s, f) => s + f.weight)));
}
