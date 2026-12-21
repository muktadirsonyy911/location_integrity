import DeviceCheck
import Flutter
import Foundation

/// Apple App Attest: one key per install, attested once, then used to sign
/// each report's hash. The key id is not secret and is kept in UserDefaults;
/// App Attest keys do not survive reinstalling the app anyway.
final class AppAttest {
  private static let keyIdDefaultsKey = "dev.muktadir.location_integrity.appAttestKeyId"

  private var service: DCAppAttestService { DCAppAttestService.shared }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "appAttestSupported":
      result(service.isSupported)
    case "appAttestKeyId":
      result(UserDefaults.standard.string(forKey: Self.keyIdDefaultsKey))
    case "appAttestClearKey":
      UserDefaults.standard.removeObject(forKey: Self.keyIdDefaultsKey)
      result(nil)
    case "appAttestRegister":
      guard let hash = (args["clientDataHash"] as? FlutterStandardTypedData)?.data else {
        result(FlutterError(code: "FAILED", message: "clientDataHash is required", details: nil))
        return true
      }
      register(clientDataHash: hash, result: result)
    case "appAttestAssert":
      guard let keyId = args["keyId"] as? String,
        let hash = (args["clientDataHash"] as? FlutterStandardTypedData)?.data
      else {
        result(FlutterError(code: "FAILED", message: "keyId and clientDataHash are required", details: nil))
        return true
      }
      signAssertion(keyId: keyId, clientDataHash: hash, result: result)
    default:
      return false
    }
    return true
  }

  private func register(clientDataHash: Data, result: @escaping FlutterResult) {
    guard service.isSupported else {
      result(FlutterError(code: "UNSUPPORTED", message: "App Attest is not supported on this device", details: nil))
      return
    }
    service.generateKey { keyId, error in
      guard let keyId = keyId else {
        Self.finish(result, Self.flutterError(error))
        return
      }
      self.service.attestKey(keyId, clientDataHash: clientDataHash) { attestation, error in
        guard let attestation = attestation else {
          Self.finish(result, Self.flutterError(error))
          return
        }
        UserDefaults.standard.set(keyId, forKey: Self.keyIdDefaultsKey)
        Self.finish(result, [
          "keyId": keyId,
          "attestation": FlutterStandardTypedData(bytes: attestation),
        ])
      }
    }
  }

  private func signAssertion(keyId: String, clientDataHash: Data, result: @escaping FlutterResult) {
    service.generateAssertion(keyId, clientDataHash: clientDataHash) { assertion, error in
      guard let assertion = assertion else {
        let dcError = error as? DCError
        if dcError?.code == .invalidKey {
          // The key is gone (for example after a restore); register again.
          UserDefaults.standard.removeObject(forKey: Self.keyIdDefaultsKey)
          Self.finish(result, FlutterError(
            code: "NOT_REGISTERED", message: "App Attest key is no longer valid",
            details: dcError?.code.rawValue))
        } else {
          Self.finish(result, Self.flutterError(error))
        }
        return
      }
      Self.finish(result, FlutterStandardTypedData(bytes: assertion))
    }
  }

  private static func flutterError(_ error: Error?) -> FlutterError {
    let dcError = error as? DCError
    let code: String
    switch dcError?.code {
    case .featureUnsupported?: code = "UNSUPPORTED"
    case .serverUnavailable?: code = "TRANSIENT"
    default: code = "FAILED"
    }
    return FlutterError(
      code: code, message: error?.localizedDescription ?? "App Attest failed",
      details: dcError?.code.rawValue)
  }

  /// App Attest calls back on a background queue; Flutter results must be
  /// delivered on the main thread.
  private static func finish(_ result: @escaping FlutterResult, _ value: Any?) {
    DispatchQueue.main.async { result(value) }
  }
}
