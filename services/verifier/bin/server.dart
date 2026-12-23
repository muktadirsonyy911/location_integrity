import 'dart:async';
import 'dart:io';

import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:location_integrity_verifier/verifier_service.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main(List<String> args) async {
  // `server healthcheck`: for Docker's HEALTHCHECK, as the image has no curl.
  if (args.firstOrNull == 'healthcheck') exit(await _healthcheck());

  final ServiceConfig config;
  try {
    config = await ServiceConfig.fromEnvironment(Platform.environment);
  } on ConfigException catch (e) {
    stderr.writeln(e);
    exit(78); // EX_CONFIG
  }

  final data = Directory(config.dataDir);
  try {
    data.createSync(recursive: true);
    File('${data.path}/.write-test')
      ..writeAsStringSync('ok')
      ..deleteSync();
  } on FileSystemException catch (e) {
    stderr.writeln('DATA_DIR ${data.path} is not writable: ${e.message}');
    exit(73); // EX_CANTCREAT
  }

  PlayIntegrityVerifier? playIntegrity;
  if (config.android) {
    playIntegrity = await PlayIntegrityVerifier.fromServiceAccount(
      packageName: config.androidPackageName!,
      serviceAccountJson: config.googleServiceAccountJson!,
      certificateSha256Digests: config.playCertificateDigests,
    );
  }

  final verifier = CheckInVerifier(
    nonces: InMemoryNonceStore(),
    keys: FileAppAttestKeyStore(data),
    history: FileCheckInHistoryStore(data),
    playIntegrity: playIntegrity,
    appAttest: config.ios
        ? AppAttestVerifier(
            teamId: config.appleTeamId!,
            bundleId: config.appleBundleId!,
            rootCertificatePem: config.appleRootCaPem!,
            allowDevelopment: config.appAttestDevelopment,
          )
        : null,
    policy: config.policy,
    serverChecks: config.serverChecks,
  );

  final handler = const Pipeline()
      .addMiddleware(_logRequests())
      .addHandler(
        buildHandler(
          verifier: verifier,
          apiKeys: config.apiKeys,
          android: config.android,
          ios: config.ios,
        ),
      );

  final server = await shelf_io.serve(
    handler,
    InternetAddress.anyIPv4,
    config.port,
  );
  stdout.writeln(
    'location_integrity verifier listening on port ${server.port} '
    '(android: ${config.android}, ios: ${config.ios}, '
    'unattested: ${config.policy.unattested.name})',
  );
  if (!config.android && !config.ios) {
    stdout.writeln(
      'No Play Integrity or App Attest configured: every check-in is '
      'treated as unattested.',
    );
  }

  late final StreamSubscription<ProcessSignal> sigterm;
  Future<void> shutdown(ProcessSignal signal) async {
    stdout.writeln('Shutting down');
    await server.close();
    playIntegrity?.close();
    await sigterm.cancel();
    exit(0);
  }

  sigterm = ProcessSignal.sigterm.watch().listen(shutdown);
  ProcessSignal.sigint.watch().listen(shutdown);
}

/// Logs method, path, status and time. Never logs bodies, which contain
/// user locations.
Middleware _logRequests() =>
    (inner) => (request) async {
      final watch = Stopwatch()..start();
      final response = await inner(request);
      stdout.writeln(
        '${request.method} /${request.url.path} ${response.statusCode} '
        '${watch.elapsedMilliseconds}ms',
      );
      return response;
    };

Future<int> _healthcheck() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final request = await client.get('127.0.0.1', port, '/health');
    final response = await request.close().timeout(const Duration(seconds: 3));
    await response.drain<void>();
    return response.statusCode == 200 ? 0 : 1;
  } on Object {
    return 1;
  } finally {
    client.close(force: true);
  }
}
