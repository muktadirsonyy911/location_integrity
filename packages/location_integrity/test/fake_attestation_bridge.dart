import 'package:flutter/services.dart';
import 'package:location_integrity/location_integrity.dart';

/// An [AttestationBridge] that records calls, for tests.
class FakeBridge implements AttestationBridge {
  FakeBridge(this.platform);

  AttestationPlatform? platform;
  String? keyId;
  int prepareCalls = 0;
  final requestedHashes = <String>[];
  final assertedHashes = <Uint8List>[];
  Uint8List? registeredHash;

  /// Errors thrown by the next token requests, in order.
  final tokenErrors = <Object>[];

  @override
  Future<AttestationPlatform?> supportedPlatform() async => platform;

  @override
  Future<void> preparePlayIntegrity(int cloudProjectNumber) async =>
      prepareCalls++;

  @override
  Future<String> requestPlayIntegrityToken(String requestHash) async {
    if (tokenErrors.isNotEmpty) throw tokenErrors.removeAt(0);
    requestedHashes.add(requestHash);
    return 'play-token';
  }

  @override
  Future<String?> storedAppAttestKeyId() async => keyId;

  @override
  Future<({String keyId, Uint8List attestation})> attestNewAppAttestKey(
      Uint8List clientDataHash) async {
    registeredHash = clientDataHash;
    keyId = 'key-1';
    return (keyId: 'key-1', attestation: Uint8List.fromList([1, 2, 3]));
  }

  @override
  Future<Uint8List> generateAppAttestAssertion(
      String keyId, Uint8List clientDataHash) async {
    assertedHashes.add(clientDataHash);
    return Uint8List.fromList([9, 9]);
  }

  @override
  Future<void> clearAppAttestKey() async => keyId = null;
}
