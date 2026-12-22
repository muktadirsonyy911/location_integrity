// Replays real recorded GPS traces (GPX) through the analyzer to measure
// false positives. Skipped unless a folder of .gpx files is given:
//
//   flutter test test/real_traces_test.dart --dart-define=TRACES_DIR=/path/to/gpx
//
// Public traces can be downloaded from https://www.openstreetmap.org/traces.
// Trace files are not committed: they belong to their authors.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:location_integrity/location_integrity.dart';

const _dir = String.fromEnvironment('TRACES_DIR');

final _point = RegExp(
  r'<trkpt[^>]*?lat="([-\d.]+)"[^>]*?lon="([-\d.]+)"[^>]*>([\s\S]*?)</trkpt>',
);
final _time = RegExp(r'<time>([^<]+)</time>');
final _hdop = RegExp(r'<hdop>([\d.]+)</hdop>');

List<LocationSample> _parse(String gpx) => [
      for (final m in _point.allMatches(gpx))
        if (_time.firstMatch(m.group(3)!) case final t?)
          LocationSample(
            latitude: double.parse(m.group(1)!),
            longitude: double.parse(m.group(2)!),
            timestamp: DateTime.parse(t.group(1)!),
            // HDOP × ~5 m is a common rough conversion to an accuracy radius.
            accuracy: switch (_hdop.firstMatch(m.group(3)!)) {
              final h? => double.parse(h.group(1)!) * 5,
              null => null,
            },
          ),
    ];

void main() {
  test('real traces produce few false positives', () {
    final files = Directory(_dir)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.gpx'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);

    var totalSamples = 0;
    final totals = <IntegritySignal, int>{};
    for (final file in files) {
      final samples = _parse(file.readAsStringSync());
      final analyzer = LocationAnalyzer();
      final counts = <IntegritySignal, int>{};
      for (final s in samples) {
        for (final f in analyzer.analyze(s, now: s.timestamp)) {
          counts.update(f.signal, (v) => v + 1, ifAbsent: () => 1);
        }
      }
      totalSamples += samples.length;
      counts
          .forEach((k, v) => totals.update(k, (t) => t + v, ifAbsent: () => v));
      final span = samples.isEmpty
          ? Duration.zero
          : samples.last.timestamp.difference(samples.first.timestamp);
      // ignore: avoid_print
      print('${file.uri.pathSegments.last}: ${samples.length} fixes over '
          '${span.inMinutes} min → '
          '${counts.isEmpty ? 'no findings' : counts.map((k, v) => MapEntry(k.name, v))}');
    }
    // ignore: avoid_print
    print('TOTAL: $totalSamples fixes → '
        '${totals.map((k, v) => MapEntry(k.name, '$v (${(v / totalSamples * 100).toStringAsFixed(2)}%)'))}');
  }, skip: _dir.isEmpty);
}
