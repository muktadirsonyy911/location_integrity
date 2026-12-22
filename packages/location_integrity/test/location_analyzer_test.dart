import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';

void main() {
  final t0 = DateTime.utc(2026, 1, 1, 9);

  LocationSample sample(
    double lat,
    double lng,
    Duration offset, {
    double accuracy = 8,
    bool? isMocked,
  }) =>
      LocationSample(
        latitude: lat,
        longitude: lng,
        accuracy: accuracy,
        timestamp: t0.add(offset),
        isMocked: isMocked,
      );

  late LocationAnalyzer analyzer;
  setUp(() => analyzer = LocationAnalyzer());

  List<IntegritySignal> signals(List<IntegrityFinding> f) =>
      f.map((e) => e.signal).toList();

  test('a normal walk produces no findings', () {
    for (var i = 0; i < 6; i++) {
      final offset = Duration(seconds: 10 * i);
      final findings = analyzer.analyze(
        sample(23.8103 + i * 0.0001, 90.4125, offset),
        now: t0.add(offset),
      );
      expect(findings, isEmpty, reason: 'step $i');
    }
  });

  test('teleporting Dhaka → Chattogram in 10 min is impossible speed', () {
    analyzer.analyze(sample(23.8103, 90.4125, Duration.zero), now: t0);
    const later = Duration(minutes: 10);
    final findings = analyzer.analyze(
      sample(22.3569, 91.7832, later),
      now: t0.add(later),
    );
    expect(signals(findings), contains(IntegritySignal.impossibleSpeed));
  });

  test('a short GPS jump is not impossible speed, a long one is', () {
    // ~110 m in 1 s (400 km/h) with no accuracy: a typical GPS glitch.
    analyzer.analyze(sample(23.8103, 90.4125, Duration.zero, accuracy: 0.0 + 2),
        now: t0);
    const later = Duration(seconds: 1);
    var findings = analyzer.analyze(
        sample(23.8113, 90.4125, later, accuracy: 2),
        now: t0.add(later));
    expect(signals(findings), isNot(contains(IntegritySignal.impossibleSpeed)));

    // ~1.1 km in 2 s is still flagged.
    const later2 = Duration(seconds: 3);
    findings = analyzer.analyze(sample(23.8213, 90.4125, later2, accuracy: 2),
        now: t0.add(later2));
    expect(signals(findings), contains(IntegritySignal.impossibleSpeed));
  });

  test('GPS drift within accuracy is not treated as speed', () {
    analyzer.analyze(sample(23.8103, 90.4125, Duration.zero, accuracy: 30),
        now: t0);
    // ~44 m jump in 1 s, but within the combined 60 m accuracy.
    const later = Duration(seconds: 1);
    final findings = analyzer.analyze(
      sample(23.8107, 90.4125, later, accuracy: 30),
      now: t0.add(later),
    );
    expect(signals(findings), isNot(contains(IntegritySignal.impossibleSpeed)));
  });

  test('mock flag from the platform is reported', () {
    final findings = analyzer.analyze(
      sample(23.8103, 90.4125, Duration.zero, isMocked: true),
      now: t0,
    );
    expect(signals(findings), contains(IntegritySignal.mockLocation));
  });

  test('implausibly precise accuracy is suspicious', () {
    final findings = analyzer.analyze(
      sample(23.8103, 90.4125, Duration.zero, accuracy: 0.5),
      now: t0,
    );
    expect(signals(findings), contains(IntegritySignal.suspiciousAccuracy));
  });

  test('poor accuracy is reported', () {
    final findings = analyzer.analyze(
      sample(23.8103, 90.4125, Duration.zero, accuracy: 500),
      now: t0,
    );
    expect(signals(findings), contains(IntegritySignal.lowAccuracy));
  });

  test('a timestamp earlier than the previous one is time travel', () {
    analyzer.analyze(sample(23.8103, 90.4125, const Duration(minutes: 1)),
        now: t0.add(const Duration(minutes: 1)));
    final findings = analyzer.analyze(
      sample(23.8104, 90.4125, Duration.zero),
      now: t0.add(const Duration(minutes: 1)),
    );
    expect(signals(findings), contains(IntegritySignal.timeTravel));
    expect(analyzer.history, hasLength(1),
        reason: 'time-travel samples are not added to history');
  });

  test('an old fix is stale', () {
    final findings = analyzer.analyze(
      sample(23.8103, 90.4125, Duration.zero),
      now: t0.add(const Duration(minutes: 10)),
    );
    expect(signals(findings), contains(IntegritySignal.staleSample));
  });

  test('identical coordinates repeated 5 times are flagged', () {
    List<IntegrityFinding> last = [];
    for (var i = 0; i < 5; i++) {
      final offset = Duration(seconds: 10 * i);
      last = analyzer.analyze(sample(23.8103, 90.4125, offset),
          now: t0.add(offset));
      if (i < 4) {
        expect(signals(last),
            isNot(contains(IntegritySignal.repeatedCoordinates)));
      }
    }
    expect(signals(last), contains(IntegritySignal.repeatedCoordinates));
  });

  test('repeated-coordinate check can be disabled', () {
    final relaxed = LocationAnalyzer(
        config: const IntegrityConfig(repeatedCoordinateCount: 0));
    List<IntegrityFinding> last = [];
    for (var i = 0; i < 8; i++) {
      final offset = Duration(seconds: 10 * i);
      last = relaxed.analyze(sample(23.8103, 90.4125, offset),
          now: t0.add(offset));
    }
    expect(last, isEmpty);
  });

  test('history is capped at historySize', () {
    final small = LocationAnalyzer(
        config:
            const IntegrityConfig(historySize: 3, repeatedCoordinateCount: 0));
    for (var i = 0; i < 10; i++) {
      final offset = Duration(seconds: 10 * i);
      small.analyze(sample(23.8103 + i * 0.0001, 90.4125, offset),
          now: t0.add(offset));
    }
    expect(small.history, hasLength(3));
  });
}
