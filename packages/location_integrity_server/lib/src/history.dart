import 'dart:math' as math;

import 'report.dart';

/// A check-in the server accepted (or sent for review), kept to compare the
/// next one against.
class CheckInRecord {
  /// Creates a record.
  const CheckInRecord({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.accuracy,
  });

  /// Creates a record from a report's sample.
  factory CheckInRecord.fromSample(SubmittedSample s) => CheckInRecord(
    latitude: s.latitude,
    longitude: s.longitude,
    timestamp: s.timestamp,
    accuracy: s.accuracy,
  );

  /// Restores a record written by [toJson].
  factory CheckInRecord.fromJson(Map<String, Object?> json) => CheckInRecord(
    latitude: (json['lat']! as num).toDouble(),
    longitude: (json['lng']! as num).toDouble(),
    timestamp: DateTime.parse(json['timestamp']! as String),
    accuracy: (json['accuracy'] as num?)?.toDouble(),
  );

  /// Position in decimal degrees.
  final double latitude, longitude;

  /// When the fix was taken.
  final DateTime timestamp;

  /// Accuracy radius in meters, if known.
  final double? accuracy;

  /// JSON form for your database.
  Map<String, Object?> toJson() => {
    'lat': latitude,
    'lng': longitude,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'accuracy': ?accuracy,
  };
}

/// Remembers each user's latest check-in, so the server can spot impossible
/// travel across check-ins, apps and devices.
abstract interface class CheckInHistoryStore {
  /// The latest check-in of [subject], or `null`.
  Future<CheckInRecord?> latest(String subject);

  /// Records [record] as the latest check-in of [subject].
  Future<void> save(String subject, CheckInRecord record);
}

/// A [CheckInHistoryStore] in memory, for tests and single-instance servers.
class InMemoryCheckInHistoryStore implements CheckInHistoryStore {
  final _latest = <String, CheckInRecord>{};

  @override
  Future<CheckInRecord?> latest(String subject) async => _latest[subject];

  @override
  Future<void> save(String subject, CheckInRecord record) async =>
      _latest[subject] = record;
}

/// Checks the server can run that the phone cannot: its own trusted clock,
/// and the user's previous check-in, even from another device.
class ServerChecks {
  /// Creates the checks.
  const ServerChecks({
    this.maxSpeedKmh = 300,
    this.maxSampleAge = const Duration(minutes: 10),
    this.maxFutureSkew = const Duration(minutes: 2),
  });

  /// Travel between two check-ins faster than this (after subtracting both
  /// accuracy radii) is flagged.
  final double maxSpeedKmh;

  /// A fix older than this by server time is flagged. Allow for slow
  /// networks and offline queues.
  final Duration maxSampleAge;

  /// A fix timestamped further than this in the future by server time is
  /// flagged.
  final Duration maxFutureSkew;

  /// Problems with [sample], given the server's [now] and the user's
  /// [previous] check-in. Empty when there are none.
  List<String> evaluate(
    SubmittedSample sample, {
    required DateTime now,
    CheckInRecord? previous,
  }) {
    final problems = <String>[];

    final age = now.difference(sample.timestamp);
    if (age > maxSampleAge) {
      problems.add('Fix is ${age.inMinutes} min old by server time');
    } else if (-age > maxFutureSkew) {
      problems.add(
        'Fix is timestamped ${(-age).inSeconds} s in the future by server '
        'time',
      );
    }

    if (previous != null) {
      final elapsed = sample.timestamp.difference(previous.timestamp);
      if (elapsed.isNegative) {
        problems.add('Fix is older than the previous check-in');
      } else {
        final distance = _haversineMeters(
          previous.latitude,
          previous.longitude,
          sample.latitude,
          sample.longitude,
        );
        final effective = math.max(
          0.0,
          distance - (previous.accuracy ?? 0) - (sample.accuracy ?? 0),
        );
        if (effective > 0) {
          final hours = elapsed.inMilliseconds / Duration.millisecondsPerHour;
          final kmh = hours == 0 ? double.infinity : effective / 1000 / hours;
          if (kmh > maxSpeedKmh) {
            problems.add(
              'Moved ${(distance / 1000).toStringAsFixed(1)} km '
              'since the previous check-in '
              '${_describe(elapsed)} earlier '
              '(${kmh.isFinite ? '${kmh.toStringAsFixed(0)} km/h' : 'instantly'})',
            );
          }
        }
      }
    }
    return problems;
  }

  static String _describe(Duration d) => d.inHours >= 1
      ? '${d.inHours} h'
      : d.inMinutes >= 1
      ? '${d.inMinutes} min'
      : '${d.inSeconds} s';

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const r = 6371008.8;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLon = rad(lon2 - lon1);
    final h =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }
}
