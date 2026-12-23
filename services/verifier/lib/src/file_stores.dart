import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:location_integrity_server/location_integrity_server.dart';

/// Writes [content] to [file] atomically: a crash leaves either the old or
/// the new content, never half a file.
Future<void> _writeAtomic(File file, String content) async {
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(content, flush: true);
  await temp.rename(file.path);
}

/// A file name for [id] that is safe on any file system.
String _fileName(String id) => '${sha256.convert(utf8.encode(id))}.json';

/// Runs tasks one at a time, so read-modify-write steps cannot interleave.
class _Lock {
  Future<void> _last = Future.value();

  Future<T> run<T>(Future<T> Function() task) {
    final result = _last.then((_) => task());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }
}

/// Stores App Attest keys as one JSON file each under `<dir>/keys`.
///
/// Safe for one service instance. Run more than one instance only with a
/// shared database store instead.
class FileAppAttestKeyStore implements AppAttestKeyStore {
  /// Creates a store in [directory], creating it if needed.
  FileAppAttestKeyStore(Directory directory)
    : _dir = Directory('${directory.path}/keys')..createSync(recursive: true);

  final Directory _dir;
  final _lock = _Lock();

  File _file(String keyId) => File('${_dir.path}/${_fileName(keyId)}');

  @override
  Future<({AppAttestKey key, String? subject})?> find(String keyId) async {
    final file = _file(keyId);
    if (!await file.exists()) return null;
    final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    return (
      key: AppAttestKey.fromJson(json['key']! as Map<String, Object?>),
      subject: json['subject'] as String?,
    );
  }

  @override
  Future<void> save(AppAttestKey key, {String? subject}) => _lock.run(
    () => _writeAtomic(
      _file(key.keyId),
      jsonEncode({'key': key.toJson(), 'subject': subject}),
    ),
  );

  @override
  Future<bool> updateCounter(
    String keyId, {
    required int expected,
    required int newCount,
  }) => _lock.run(() async {
    final entry = await find(keyId);
    if (entry == null || entry.key.signCount != expected) return false;
    entry.key.signCount = newCount;
    await _writeAtomic(
      _file(keyId),
      jsonEncode({'key': entry.key.toJson(), 'subject': entry.subject}),
    );
    return true;
  });
}

/// Stores each user's latest check-in as a JSON file under `<dir>/history`.
class FileCheckInHistoryStore implements CheckInHistoryStore {
  /// Creates a store in [directory], creating it if needed.
  FileCheckInHistoryStore(Directory directory)
    : _dir = Directory('${directory.path}/history')
        ..createSync(recursive: true);

  final Directory _dir;
  final _lock = _Lock();

  File _file(String subject) => File('${_dir.path}/${_fileName(subject)}');

  @override
  Future<CheckInRecord?> latest(String subject) async {
    final file = _file(subject);
    if (!await file.exists()) return null;
    return CheckInRecord.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, Object?>,
    );
  }

  @override
  Future<void> save(String subject, CheckInRecord record) => _lock.run(
    () => _writeAtomic(_file(subject), jsonEncode(record.toJson())),
  );
}
