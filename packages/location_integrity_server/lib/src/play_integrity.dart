import 'dart:convert';

import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;

/// Thrown when the Play Integrity decode call itself fails (network, auth,
/// malformed token). A token that decodes but fails checks yields a
/// [PlayIntegrityVerdict] with [PlayIntegrityVerdict.isValid] `false`.
class PlayIntegrityException implements Exception {
  /// Creates the exception.
  const PlayIntegrityException(this.message, {this.statusCode});

  /// What failed, for logs.
  final String message;

  /// The HTTP status of the decode call, if any.
  final int? statusCode;

  @override
  String toString() => 'PlayIntegrityException($statusCode): $message';
}

/// The checked result of a decoded Play Integrity token.
class PlayIntegrityVerdict {
  /// Creates a verdict.
  const PlayIntegrityVerdict({
    required this.failures,
    required this.deviceRecognitionVerdict,
    required this.appRecognitionVerdict,
    required this.payload,
  });

  /// Every check that failed; empty when the token is acceptable.
  final List<String> failures;

  /// For example `[MEETS_DEVICE_INTEGRITY]`. Empty when the device failed.
  final List<String> deviceRecognitionVerdict;

  /// For example `PLAY_RECOGNIZED` or `UNRECOGNIZED_VERSION`.
  final String? appRecognitionVerdict;

  /// The full decoded `tokenPayloadExternal`, for your logs.
  final Map<String, Object?> payload;

  /// Whether every check passed.
  bool get isValid => failures.isEmpty;
}

/// Decodes Play Integrity standard-request tokens with Google's API and
/// checks the verdict against your app.
///
/// [client] must be authorized for the
/// `https://www.googleapis.com/auth/playintegrity` scope, for example from
/// `package:googleapis_auth`:
///
/// ```dart
/// final client = await clientViaServiceAccount(credentials,
///     ['https://www.googleapis.com/auth/playintegrity']);
/// ```
class PlayIntegrityVerifier {
  /// Creates a verifier.
  ///
  /// [certificateSha256Digests] are your app signing certificate digests, in
  /// hex (as Play Console shows them, colons allowed) or base64url. When
  /// empty, the certificate check is skipped; set it in production.
  PlayIntegrityVerifier({
    required this.packageName,
    required this.client,
    Iterable<String> certificateSha256Digests = const [],
    this.maxTokenAge = const Duration(minutes: 5),
    this.requirePlayRecognized = true,
    this.requiredDeviceVerdict = 'MEETS_DEVICE_INTEGRITY',
    this.requireLicensed = false,
    DateTime Function()? clock,
  }) : _digests = certificateSha256Digests.map(_normalizeDigest).toSet(),
       _clock = clock ?? DateTime.now;

  /// Creates a verifier authorized with a Google service account key, the
  /// JSON file you download from the Google Cloud console:
  ///
  /// ```dart
  /// final playIntegrity = await PlayIntegrityVerifier.fromServiceAccount(
  ///   packageName: 'com.example.app',
  ///   serviceAccountJson: await File('service-account.json').readAsString(),
  /// );
  /// ```
  ///
  /// The other parameters are the same as the main constructor's. Call
  /// [close] when shutting down.
  static Future<PlayIntegrityVerifier> fromServiceAccount({
    required String packageName,
    required String serviceAccountJson,
    Iterable<String> certificateSha256Digests = const [],
    Duration maxTokenAge = const Duration(minutes: 5),
    bool requirePlayRecognized = true,
    String? requiredDeviceVerdict = 'MEETS_DEVICE_INTEGRITY',
    bool requireLicensed = false,
  }) async {
    final client = await clientViaServiceAccount(
      ServiceAccountCredentials.fromJson(serviceAccountJson),
      const [scope],
    );
    return PlayIntegrityVerifier(
      packageName: packageName,
      client: client,
      certificateSha256Digests: certificateSha256Digests,
      maxTokenAge: maxTokenAge,
      requirePlayRecognized: requirePlayRecognized,
      requiredDeviceVerdict: requiredDeviceVerdict,
      requireLicensed: requireLicensed,
    );
  }

  /// The OAuth scope needed to decode integrity tokens.
  static const String scope = 'https://www.googleapis.com/auth/playintegrity';

  /// Your Android application id.
  final String packageName;

  /// Tokens older than this are rejected.
  final Duration maxTokenAge;

  /// Require `appRecognitionVerdict == PLAY_RECOGNIZED`. Turn off only for
  /// testing builds installed outside Play.
  final bool requirePlayRecognized;

  /// A label that must appear in `deviceRecognitionVerdict`, or `null` to
  /// skip the device check. Use `MEETS_STRONG_INTEGRITY` for the strictest
  /// policy.
  final String? requiredDeviceVerdict;

  /// Require `appLicensingVerdict == LICENSED`.
  final bool requireLicensed;

  /// HTTP client authorized for the Play Integrity scope.
  final http.Client client;

  final Set<String> _digests;
  final DateTime Function() _clock;

  /// Closes the HTTP client.
  void close() => client.close();

  /// Decodes [token] with Google and checks it against
  /// [expectedRequestHash].
  Future<PlayIntegrityVerdict> verify({
    required String token,
    required String expectedRequestHash,
  }) async {
    final uri = Uri.https(
      'playintegrity.googleapis.com',
      '/v1/$packageName:decodeIntegrityToken',
    );
    final http.Response response;
    try {
      response = await client.post(
        uri,
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'integrityToken': token}),
      );
    } on Exception catch (e) {
      throw PlayIntegrityException('Decode request failed: $e');
    }
    if (response.statusCode != 200) {
      final snippet = response.body.length > 300
          ? '${response.body.substring(0, 300)}…'
          : response.body;
      throw PlayIntegrityException(
        'Decode failed: $snippet',
        statusCode: response.statusCode,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const PlayIntegrityException('Decode response is not JSON');
    }
    final payload = decoded is Map<String, Object?>
        ? decoded['tokenPayloadExternal']
        : null;
    if (payload is! Map<String, Object?>) {
      throw const PlayIntegrityException(
        'Decode response has no tokenPayloadExternal',
      );
    }
    return evaluate(payload, expectedRequestHash: expectedRequestHash);
  }

  /// Checks an already decoded `tokenPayloadExternal`.
  PlayIntegrityVerdict evaluate(
    Map<String, Object?> payload, {
    required String expectedRequestHash,
  }) {
    final failures = <String>[];
    Map<String, Object?> section(String name) =>
        payload[name] is Map<String, Object?>
        ? payload[name]! as Map<String, Object?>
        : const {};

    final request = section('requestDetails');
    if (request['requestPackageName'] != packageName) {
      failures.add(
        'requestPackageName is ${request['requestPackageName']}, '
        'expected $packageName',
      );
    }
    if (request['requestHash'] != expectedRequestHash) {
      failures.add('requestHash does not match the payload');
    }
    final millis = int.tryParse('${request['timestampMillis']}');
    if (millis == null) {
      failures.add('timestampMillis is missing');
    } else {
      final age = _clock().difference(
        DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
      );
      if (age > maxTokenAge) {
        failures.add(
          'Token is ${age.inSeconds} s old '
          '(limit ${maxTokenAge.inSeconds} s)',
        );
      } else if (age < const Duration(minutes: -1)) {
        failures.add('Token timestamp is in the future');
      }
    }

    final app = section('appIntegrity');
    final appVerdict = app['appRecognitionVerdict'] as String?;
    if (requirePlayRecognized && appVerdict != 'PLAY_RECOGNIZED') {
      failures.add('appRecognitionVerdict is $appVerdict');
    }
    if (app.containsKey('packageName') && app['packageName'] != packageName) {
      failures.add('appIntegrity.packageName is ${app['packageName']}');
    }
    if (_digests.isNotEmpty) {
      final certs = (app['certificateSha256Digest'] as List<Object?>? ?? [])
          .whereType<String>()
          .map(_normalizeDigest);
      if (!certs.any(_digests.contains)) {
        failures.add('App signing certificate is not one of yours');
      }
    }

    final device =
        (section('deviceIntegrity')['deviceRecognitionVerdict']
                    as List<Object?>? ??
                const [])
            .whereType<String>()
            .toList();
    final requiredDevice = requiredDeviceVerdict;
    if (requiredDevice != null && !device.contains(requiredDevice)) {
      failures.add(
        'Device verdict ${device.isEmpty ? 'is empty' : device} '
        'lacks $requiredDevice',
      );
    }

    if (requireLicensed) {
      final licensing = section('accountDetails')['appLicensingVerdict'];
      if (licensing != 'LICENSED') {
        failures.add('appLicensingVerdict is $licensing');
      }
    }

    return PlayIntegrityVerdict(
      failures: failures,
      deviceRecognitionVerdict: device,
      appRecognitionVerdict: appVerdict,
      payload: payload,
    );
  }

  /// Hex (with or without colons) or base64/base64url → unpadded base64url.
  static String _normalizeDigest(String digest) {
    final hex = digest.replaceAll(':', '');
    if (hex.length == 64 && RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
      final bytes = [
        for (var i = 0; i < 64; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ];
      return base64Url.encode(bytes).replaceAll('=', '');
    }
    return digest.replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
  }
}
