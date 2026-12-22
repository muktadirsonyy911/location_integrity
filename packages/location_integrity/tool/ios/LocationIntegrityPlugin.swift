import Flutter
import MachO
import UIKit

/// Flutter entry point: device checks and App Attest attestation.
public class LocationIntegrityPlugin: NSObject, FlutterPlugin {
  private let appAttest = AppAttest()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "dev.muktadir/location_integrity",
      binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(LocationIntegrityPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if appAttest.handle(call, result: result) { return }
    switch call.method {
    case "checkDevice":
      // File-system and dyld scans stay off the main thread.
      DispatchQueue.global(qos: .userInitiated).async {
        let checks = DeviceChecks().run()
        DispatchQueue.main.async { result(checks) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Device integrity heuristics for iOS. A determined attacker can hide from
/// all of them; treat results as signals, not proof.
final class DeviceChecks {
  private var details: [String] = []

  func run() -> [String: Any] {
    details.removeAll()
    let jailbroken = isJailbroken()
    let simulator = isSimulator()
    let debugger = isDebuggerAttached()
    let hooked = isHooked()
    return [
      "isRooted": jailbroken,
      "isEmulator": simulator,
      "isDeveloperMode": false,  // Not reliably detectable on iOS.
      "isDebuggerAttached": debugger,
      "isHooked": hooked,
      "spoofingApps": [String](),  // iOS apps cannot list other apps.
      "details": details,
    ]
  }

  // MARK: Jailbreak

  private let jailbreakPaths = [
    "/Applications/Cydia.app",
    "/Applications/Sileo.app",
    "/Library/MobileSubstrate/MobileSubstrate.dylib",
    "/bin/bash",
    "/usr/sbin/sshd",
    "/etc/apt",
    "/private/var/lib/apt/",
    "/var/jb",  // rootless jailbreaks
  ]

  private func isJailbroken() -> Bool {
    #if targetEnvironment(simulator)
      return false
    #else
      var found = false
      for path in jailbreakPaths where FileManager.default.fileExists(atPath: path) {
        details.append("Jailbreak artifact found: \(path)")
        found = true
      }

      let probe = "/private/location_integrity_probe.txt"
      do {
        try "x".write(toFile: probe, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(atPath: probe)
        details.append("App can write outside its sandbox")
        found = true
      } catch {
        // Expected on a stock device.
      }

      // Requires these schemes in the host app's LSApplicationQueriesSchemes.
      for scheme in ["cydia://", "sileo://", "zbra://"] {
        if let url = URL(string: scheme), UIApplication.shared.canOpenURL(url) {
          details.append("Jailbreak store URL scheme available: \(scheme)")
          found = true
        }
      }
      return found
    #endif
  }

  // MARK: Simulator

  private func isSimulator() -> Bool {
    #if targetEnvironment(simulator)
      return true
    #else
      return false
    #endif
  }

  // MARK: Debugger

  private func isDebuggerAttached() -> Bool {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    let rc = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
    guard rc == 0 else { return false }
    let attached = (info.kp_proc.p_flag & P_TRACED) != 0
    if attached { details.append("Process is being traced by a debugger") }
    return attached
  }

  // MARK: Hooking

  private let hookMarkers = [
    "frida", "substrate", "substitute", "libhooker", "cycript", "sslkillswitch",
  ]

  private func isHooked() -> Bool {
    for index in 0..<_dyld_image_count() {
      guard let cName = _dyld_get_image_name(index) else { continue }
      let name = String(cString: cName).lowercased()
      if hookMarkers.contains(where: { name.contains($0) }) {
        details.append("Suspicious library loaded: \(name)")
        return true
      }
    }
    return false
  }
}
