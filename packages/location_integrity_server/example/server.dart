// A minimal check-in server using only dart:io.
//
//   export PACKAGE_NAME=com.example.app
//   export GOOGLE_APPLICATION_CREDENTIALS=service-account.json
//   export APPLE_TEAM_ID=ABCDE12345 APPLE_BUNDLE_ID=com.example.app
//   export APPLE_ROOT_PEM=Apple_App_Attestation_Root_CA.pem
//   dart run example/server.dart
//
// Endpoints:
//   GET  /attest/challenge   → {"challenge": "..."}
//   POST /attest/register    ← DeviceRegistration.toJson()  (iOS, once)
//   POST /checkin            ← AttestedReport.toJson()
//
// The user id comes from an `x-user-id` header to keep the example short.
// In production, take it from your authenticated session instead.
import 'dart:convert';
import 'dart:io';

import 'package:googleapis_auth/auth_io.dart';
import 'package:location_integrity_server/location_integrity_server.dart';

Future<void> main() async {
  final env = Platform.environment;

  PlayIntegrityVerifier? playIntegrity;
  final credentialsPath = env['GOOGLE_APPLICATION_CREDENTIALS'];
  if (credentialsPath != null) {
    final credentials = ServiceAccountCredentials.fromJson(
      await File(credentialsPath).readAsString(),
    );
    playIntegrity = PlayIntegrityVerifier(
      packageName: env['PACKAGE_NAME']!,
      client: await clientViaServiceAccount(credentials, [
        'https://www.googleapis.com/auth/playintegrity',
      ]),
      // certificateSha256Digests: ['AB:CD:...'],  // from Play Console
    );
  }

  AppAttestVerifier? appAttest;
  final rootPath = env['APPLE_ROOT_PEM'];
  if (rootPath != null) {
    appAttest = AppAttestVerifier(
      teamId: env['APPLE_TEAM_ID']!,
      bundleId: env['APPLE_BUNDLE_ID']!,
      rootCertificatePem: await File(rootPath).readAsString(),
      allowDevelopment: env['APP_ATTEST_DEVELOPMENT'] == 'true',
    );
  }

  // Use database-backed stores when running more than one instance.
  final verifier = CheckInVerifier(
    nonces: InMemoryNonceStore(),
    keys: InMemoryAppAttestKeyStore(),
    playIntegrity: playIntegrity,
    appAttest: appAttest,
  );

  final server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
  stdout.writeln('Listening on http://localhost:${server.port}');

  await for (final request in server) {
    try {
      await _handle(request, verifier);
    } on Object catch (e, st) {
      stderr.writeln('Error: $e\n$st');
      await _json(request, 500, {'error': 'internal error'});
    }
  }
}

Future<void> _handle(HttpRequest request, CheckInVerifier verifier) async {
  final user = request.headers.value('x-user-id');
  if (user == null) {
    return _json(request, 401, {'error': 'missing x-user-id'});
  }
  final route = '${request.method} ${request.uri.path}';

  switch (route) {
    case 'GET /attest/challenge':
      final challenge = await verifier.issueChallenge(subject: user);
      return _json(request, 200, {'challenge': challenge});

    case 'POST /attest/register':
      final body = await _body(request);
      final result = await verifier.registerDevice(body, subject: user);
      if (!result.accepted) {
        stderr.writeln('Registration refused: ${result.problem}');
      }
      return _json(request, result.accepted ? 200 : 400, {
        'accepted': result.accepted,
      });

    case 'POST /checkin':
      final body = await _body(request);
      final CheckInResult result;
      try {
        result = await verifier.verifyCheckIn(body, subject: user);
      } on PlayIntegrityException catch (e) {
        // Google unreachable: a temporary error, not fraud. Ask to retry.
        stderr.writeln(e);
        return _json(request, 503, {'error': 'try again later'});
      }
      // Store result.report!.json with the check-in for auditing, and log
      // result.problems. Do not send problems to the client.
      stdout.writeln('$user: ${result.decision.name} ${result.problems}');
      return _json(request, 200, {'decision': result.decision.name});

    default:
      return _json(request, 404, {'error': 'not found'});
  }
}

Future<Map<String, Object?>> _body(HttpRequest request) async {
  try {
    final decoded = jsonDecode(await utf8.decodeStream(request));
    return decoded is Map<String, Object?> ? decoded : const {};
  } on FormatException {
    return const {}; // rejected by the verifier as malformed
  }
}

Future<void> _json(HttpRequest request, int status, Object body) async {
  request.response
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..write(jsonEncode(body));
  await request.response.close();
}
