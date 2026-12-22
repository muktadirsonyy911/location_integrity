import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:location_integrity/location_integrity.dart';

void main() => runApp(const ExampleApp());

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'location_integrity',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
        home: const DemoPage(),
      );
}

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  final _integrity = LocationIntegrity();

  /// A demo office in Dhaka. In a real app this comes from your backend.
  static const _office = CircularGeofence(
    center: GeoCoordinate(23.8103, 90.4125),
    radiusMeters: 100,
  );

  IntegrityReport? _report;
  String _label = 'Tap a scenario';
  bool _deviceChecks = true;

  // In a real app, build samples from your location plugin, e.g. geolocator:
  //   LocationSample.fromGeolocator(position.toJson())
  // and use _integrity.checkIn(...) to attest them for your server.
  Future<void> _run(String label, List<LocationSample> samples) async {
    _integrity.reset();
    IntegrityReport? report;
    for (final s in samples) {
      report = await _integrity.verify(s,
          geofence: _office, includeDeviceChecks: _deviceChecks);
    }
    setState(() {
      _label = label;
      _report = report;
    });
  }

  LocationSample _at(double lat, double lng, Duration ago,
          {double accuracy = 8, bool? mocked, double? speed}) =>
      LocationSample(
        latitude: lat,
        longitude: lng,
        accuracy: accuracy,
        timestamp: DateTime.now().subtract(ago),
        isMocked: mocked,
        speed: speed,
      );

  void _normalWalk() => _run('Normal walk into the office', [
        _at(23.8095, 90.4125, const Duration(seconds: 60)),
        _at(23.8099, 90.4125, const Duration(seconds: 30)),
        _at(23.8103, 90.4125, Duration.zero),
      ]);

  void _teleport() => _run('Chattogram → Dhaka in 2 minutes', [
        _at(22.3569, 91.7832, const Duration(minutes: 2)),
        _at(23.8103, 90.4125, Duration.zero),
      ]);

  void _mockApp() => _run('Mock provider, perfect accuracy', [
        _at(23.8103, 90.4125, Duration.zero, accuracy: 0, mocked: true),
      ]);

  /// A joystick app pushing the pin north at a steady pace, reporting 0 m/s.
  void _joystick() => _run('Joystick spoofer: steady straight line', [
        for (var i = 7; i >= 0; i--)
          _at(23.8033 + (7 - i) * 0.001, 90.4125, Duration(seconds: 5 * i),
              speed: 0),
      ]);

  /// The user set the phone clock back 45 minutes to fake an on-time
  /// check-in. The GNSS fix still carries the real time.
  void _clockBack() => _run('Phone clock set back 45 minutes', [
        _at(23.8103, 90.4125, const Duration(minutes: -45)),
      ]);

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      appBar: AppBar(title: const Text('location_integrity demo')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton(onPressed: _normalWalk, child: const Text('Normal')),
            FilledButton(onPressed: _teleport, child: const Text('Teleport')),
            FilledButton(onPressed: _mockApp, child: const Text('Mock GPS')),
            FilledButton(
                onPressed: _joystick, child: const Text('Joystick route')),
            FilledButton(
                onPressed: _clockBack, child: const Text('Clock set back')),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Include device checks'),
            subtitle: const Text('Root, emulator, hooking, fake-GPS apps'),
            value: _deviceChecks,
            onChanged: (v) => setState(() => _deviceChecks = v),
          ),
          const SizedBox(height: 8),
          Text(_label, style: Theme.of(context).textTheme.titleMedium),
          if (report != null) ...[
            const SizedBox(height: 12),
            _ScoreCard(report: report),
            const SizedBox(height: 12),
            Text('Inside office geofence: ${report.insideGeofence}'),
            if (report.device case final device?)
              Text('Device checks available: ${device.available}'),
            const Divider(height: 32),
            if (report.findings.isEmpty) const Text('No findings ✅'),
            for (final f in report.findings)
              ListTile(
                dense: true,
                leading: Text('+${f.weight}'),
                title: Text(f.signal.name),
                subtitle: Text(f.message),
              ),
            ExpansionTile(
              title: const Text('JSON sent to your server'),
              children: [
                SelectableText(
                  const JsonEncoder.withIndent('  ').convert(report.toJson()),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ScoreCard extends StatelessWidget {
  const _ScoreCard({required this.report});

  final IntegrityReport report;

  @override
  Widget build(BuildContext context) {
    final color = switch (report.riskLevel) {
      RiskLevel.low => Colors.green,
      RiskLevel.medium => Colors.orange,
      RiskLevel.high => Colors.red,
    };
    return Card(
      color: color.withValues(alpha: 0.12),
      child: ListTile(
        leading: Icon(Icons.shield, color: color),
        title: Text('Risk score: ${report.riskScore} / 100'),
        subtitle: Text('Level: ${report.riskLevel.name}'),
      ),
    );
  }
}
