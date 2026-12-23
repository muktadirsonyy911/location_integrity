import 'dart:io';

import 'package:location_integrity_server/location_integrity_server.dart';

/// A configuration problem, reported at startup.
class ConfigException implements Exception {
  /// Creates an exception.
  const ConfigException(this.message);

  /// What is wrong and how to fix it.
  final String message;

  @override
  String toString() => 'Configuration error: $message';
}

/// Service settings, read from environment variables (see README.md).
class ServiceConfig {
  /// Creates a configuration.
  const ServiceConfig({
    required this.apiKeys,
    this.port = 8080,
    this.dataDir = '/data',
    this.androidPackageName,
    this.googleServiceAccountJson,
    this.playCertificateDigests = const [],
    this.appleTeamId,
    this.appleBundleId,
    this.appleRootCaPem,
    this.appAttestDevelopment = false,
    this.policy = const DecisionPolicy(),
    this.serverChecks = const ServerChecks(),
  });

  /// Reads the configuration from [env]. Throws [ConfigException] when a
  /// setting is missing or invalid.
  static Future<ServiceConfig> fromEnvironment(Map<String, String> env) async {
    String? get(String name) {
      final value = env[name]?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    Future<String?> fileOrValue(String valueName, String fileName) async {
      final value = get(valueName);
      if (value != null) return value;
      final path = get(fileName);
      if (path == null) return null;
      final file = File(path);
      if (!await file.exists()) {
        throw ConfigException(
          '$fileName points to $path, which does not exist',
        );
      }
      return file.readAsString();
    }

    Decision decision(String name, Decision fallback) {
      final value = get(name);
      if (value == null) return fallback;
      return Decision.values.firstWhere(
        (d) => d.name == value,
        orElse: () => throw ConfigException(
          '$name must be accept, review or reject, not "$value"',
        ),
      );
    }

    double number(String name, double fallback) {
      final value = get(name);
      if (value == null) return fallback;
      return double.tryParse(value) ??
          (throw ConfigException('$name must be a number, not "$value"'));
    }

    final apiKeys = (get('VERIFIER_API_KEYS') ?? get('VERIFIER_API_KEY') ?? '')
        .split(',')
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toList();
    if (apiKeys.isEmpty) {
      throw const ConfigException(
        'Set VERIFIER_API_KEY to a long random secret, for example the output '
        'of `openssl rand -hex 32`. Your backend sends it as '
        '"Authorization: Bearer <key>".',
      );
    }
    if (apiKeys.any((k) => k.length < 32)) {
      throw const ConfigException(
        'VERIFIER_API_KEY must be at least 32 characters long',
      );
    }

    final outside = get('DECISION_OUTSIDE_GEOFENCE');
    final policy = DecisionPolicy(
      lowRisk: decision('DECISION_LOW_RISK', Decision.accept),
      mediumRisk: decision('DECISION_MEDIUM_RISK', Decision.review),
      highRisk: decision('DECISION_HIGH_RISK', Decision.reject),
      unattested: decision('DECISION_UNATTESTED', Decision.review),
      serverFinding: decision('DECISION_SERVER_FINDING', Decision.review),
      outsideGeofence: outside == null || outside == 'ignore'
          ? null
          : decision('DECISION_OUTSIDE_GEOFENCE', Decision.review),
    );

    final config = ServiceConfig(
      apiKeys: apiKeys,
      port: int.tryParse(get('PORT') ?? '') ?? 8080,
      dataDir: get('DATA_DIR') ?? '/data',
      androidPackageName: get('ANDROID_PACKAGE_NAME'),
      googleServiceAccountJson: await fileOrValue(
        'GOOGLE_SERVICE_ACCOUNT_JSON',
        'GOOGLE_APPLICATION_CREDENTIALS',
      ),
      playCertificateDigests: (get('PLAY_CERTIFICATE_SHA256') ?? '')
          .split(',')
          .map((d) => d.trim())
          .where((d) => d.isNotEmpty)
          .toList(),
      appleTeamId: get('APPLE_TEAM_ID'),
      appleBundleId: get('APPLE_BUNDLE_ID'),
      appleRootCaPem: await fileOrValue('APPLE_ROOT_CA', 'APPLE_ROOT_CA_FILE'),
      appAttestDevelopment: get('APP_ATTEST_DEVELOPMENT') == 'true',
      policy: policy,
      serverChecks: ServerChecks(
        maxSpeedKmh: number('MAX_SPEED_KMH', 300),
        maxSampleAge: Duration(
          seconds: number('MAX_SAMPLE_AGE_SECONDS', 600).round(),
        ),
      ),
    );
    config._validate();
    return config;
  }

  void _validate() {
    if ((androidPackageName == null) != (googleServiceAccountJson == null)) {
      throw const ConfigException(
        'Android needs both ANDROID_PACKAGE_NAME and a service account '
        '(GOOGLE_SERVICE_ACCOUNT_JSON or GOOGLE_APPLICATION_CREDENTIALS)',
      );
    }
    final apple = [appleTeamId, appleBundleId];
    if (apple.any((v) => v != null) && apple.any((v) => v == null)) {
      throw const ConfigException(
        'iOS needs both APPLE_TEAM_ID and APPLE_BUNDLE_ID',
      );
    }
    if (appleTeamId != null && appleRootCaPem == null) {
      throw const ConfigException(
        'iOS needs Apple\'s root certificate: set APPLE_ROOT_CA_FILE',
      );
    }
  }

  /// Secrets accepted in the `Authorization: Bearer` header. More than one
  /// allows rotating keys without downtime.
  final List<String> apiKeys;

  /// Port to listen on.
  final int port;

  /// Where App Attest keys and check-in history are stored.
  final String dataDir;

  /// Android application id. With [googleServiceAccountJson], enables
  /// Play Integrity.
  final String? androidPackageName;

  /// Service account key JSON with access to the Play Integrity API.
  final String? googleServiceAccountJson;

  /// App signing certificate SHA-256 digests from Play Console.
  final List<String> playCertificateDigests;

  /// Apple team id. With [appleBundleId], enables App Attest.
  final String? appleTeamId;

  /// iOS bundle id.
  final String? appleBundleId;

  /// Apple App Attestation Root CA in PEM form.
  final String? appleRootCaPem;

  /// Whether App Attest keys from development builds are accepted.
  final bool appAttestDevelopment;

  /// How outcomes map to decisions.
  final DecisionPolicy policy;

  /// Server-side checks.
  final ServerChecks serverChecks;

  /// Whether Android check-ins can be verified.
  bool get android => androidPackageName != null;

  /// Whether iOS check-ins can be verified.
  bool get ios => appleTeamId != null;
}
