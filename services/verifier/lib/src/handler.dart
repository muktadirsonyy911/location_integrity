import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:location_integrity_server/location_integrity_server.dart';
import 'package:shelf/shelf.dart';

/// The largest request body accepted, in bytes.
const maxBodyBytes = 256 * 1024;

/// Builds the HTTP handler.
///
/// Every route except `GET /health` needs `Authorization: Bearer <key>`
/// with one of [apiKeys]. The `subject` in each request is your user id:
/// the service ties nonces, App Attest keys and history to it.
Handler buildHandler({
  required CheckInVerifier verifier,
  required List<String> apiKeys,
  bool android = false,
  bool ios = false,
  void Function(String message)? log,
}) {
  final void Function(String) write = log ?? stderr.writeln;
  final keyDigests = apiKeys.map(_digest).toList();

  Future<Response> route(Request request) async {
    final path = '${request.method} /${request.url.path}';
    if (path == 'GET /health') {
      return _json(200, {'status': 'ok', 'android': android, 'ios': ios});
    }

    if (!_authorized(request, keyDigests)) {
      return _json(401, {'error': 'unauthorized'});
    }

    final handler = switch (path) {
      'POST /v1/challenge' => _challenge,
      'POST /v1/register' => _register,
      'POST /v1/check-in' => _checkIn,
      _ => null,
    };
    if (handler == null) return _json(404, {'error': 'not found'});

    final body = await _readBody(request);
    if (body == null) {
      return _json(400, {'error': 'body must be a JSON object'});
    }
    final subject = body['subject'];
    if (subject is! String || subject.isEmpty || subject.length > 256) {
      return _json(400, {
        'error': 'subject must be your user id, 1 to 256 characters',
      });
    }
    return handler(verifier, body, subject, write);
  }

  return (request) async {
    try {
      return await route(request);
    } on Object catch (e, st) {
      write('Internal error: $e\n$st');
      return _json(500, {'error': 'internal error'});
    }
  };
}

Future<Response> _challenge(
  CheckInVerifier verifier,
  Map<String, Object?> body,
  String subject,
  void Function(String) log,
) async {
  final challenge = await verifier.issueChallenge(subject: subject);
  return _json(200, {'challenge': challenge});
}

Future<Response> _register(
  CheckInVerifier verifier,
  Map<String, Object?> body,
  String subject,
  void Function(String) log,
) async {
  final registration = body['registration'];
  if (registration is! Map<String, Object?>) {
    return _json(400, {'error': 'registration must be a JSON object'});
  }
  final result = await verifier.registerDevice(registration, subject: subject);
  return _json(200, {
    'accepted': result.accepted,
    if (result.problem != null) 'problem': result.problem,
  });
}

Future<Response> _checkIn(
  CheckInVerifier verifier,
  Map<String, Object?> body,
  String subject,
  void Function(String) log,
) async {
  final checkIn = body['checkIn'];
  if (checkIn is! Map<String, Object?>) {
    return _json(400, {'error': 'checkIn must be a JSON object'});
  }
  final CheckInResult result;
  try {
    result = await verifier.verifyCheckIn(checkIn, subject: subject);
  } on PlayIntegrityException catch (e) {
    // Google could not be reached: a temporary error, not fraud.
    log('Play Integrity unavailable: $e');
    return _json(503, {'error': 'play integrity unavailable, retry later'});
  }
  final report = result.report;
  return _json(200, {
    ...result.toJson(),
    'serverFindings': result.serverFindings,
    if (report?.sample case final s?)
      'sample': {
        'lat': s.latitude,
        'lng': s.longitude,
        'timestamp': s.timestamp.toUtc().toIso8601String(),
        if (s.accuracy != null) 'accuracy': s.accuracy,
      },
    if (report != null) 'insideGeofence': report.insideGeofence,
    if (report != null) 'report': report.json,
  });
}

bool _authorized(Request request, List<Digest> keyDigests) {
  final header = request.headers['authorization'];
  if (header == null || !header.startsWith('Bearer ')) return false;
  final given = _digest(header.substring(7).trim());
  // Compare digests in constant time, so timing reveals nothing about keys.
  var match = false;
  for (final expected in keyDigests) {
    var diff = 0;
    for (var i = 0; i < expected.bytes.length; i++) {
      diff |= expected.bytes[i] ^ given.bytes[i];
    }
    match |= diff == 0;
  }
  return match;
}

Digest _digest(String key) => sha256.convert(utf8.encode(key));

Future<Map<String, Object?>?> _readBody(Request request) async {
  final length = request.contentLength;
  if (length != null && length > maxBodyBytes) return null;
  final bytes = <int>[];
  await for (final chunk in request.read()) {
    bytes.addAll(chunk);
    if (bytes.length > maxBodyBytes) return null;
  }
  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Response _json(int status, Object body) => Response(
  status,
  body: jsonEncode(body),
  headers: {'content-type': 'application/json'},
);
