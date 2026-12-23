import Foundation

#if canImport(UIKit)
    import UIKit
#endif
#if canImport(MachO)
    import MachO
#endif

/// Device integrity heuristics: jailbreak, simulator, debugger and hooking
/// frameworks. A determined attacker can hide from all of them; treat results
/// as signals, not proof.
public struct DeviceChecker: Sendable {
    public init() {}

    /// Runs every check. File and library scans run off the main thread; the
    /// URL scheme check runs on the main thread, as UIKit requires.
    public func check() async -> DeviceIntegrity {
        var details: [String] = []
        var jailbroken = Self.jailbreakFiles(&details)
        if await Self.jailbreakSchemes(&details) { jailbroken = true }
        let simulator = Self.isSimulator
        let debugger = Self.isDebuggerAttached(&details)
        let hooked = Self.isHooked(&details)
        return DeviceIntegrity(
            isRooted: jailbroken,
            isEmulator: simulator,
            // Developer Mode, other apps and the time setting are not readable on iOS.
            isDebuggerAttached: debugger,
            isHooked: hooked,
            details: details)
    }

    private static let jailbreakPaths = [
        "/Applications/Cydia.app",
        "/Applications/Sileo.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib",
        "/bin/bash",
        "/usr/sbin/sshd",
        "/etc/apt",
        "/private/var/lib/apt/",
        "/var/jb",  // rootless jailbreaks
    ]

    private static var isSimulator: Bool {
        #if targetEnvironment(simulator)
            return true
        #else
            return false
        #endif
    }

    private static func jailbreakFiles(_ details: inout [String]) -> Bool {
        #if os(iOS) && !targetEnvironment(simulator)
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
            return found
        #else
            return false
        #endif
    }

    /// Needs `cydia`, `sileo` and `zbra` in the app's `LSApplicationQueriesSchemes`.
    private static func jailbreakSchemes(_ details: inout [String]) async -> Bool {
        #if os(iOS) && !targetEnvironment(simulator)
            let available = await MainActor.run {
                ["cydia://", "sileo://", "zbra://"].filter {
                    URL(string: $0).map(UIApplication.shared.canOpenURL) ?? false
                }
            }
            for scheme in available { details.append("Jailbreak store URL scheme available: \(scheme)") }
            return !available.isEmpty
        #else
            return false
        #endif
    }

    private static func isDebuggerAttached(_ details: inout [String]) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else { return false }
        let attached = (info.kp_proc.p_flag & P_TRACED) != 0
        if attached { details.append("Process is being traced by a debugger") }
        return attached
    }

    private static let hookMarkers = ["frida", "substrate", "substitute", "libhooker", "cycript", "sslkillswitch"]

    private static func isHooked(_ details: inout [String]) -> Bool {
        #if canImport(MachO)
            for index in 0..<_dyld_image_count() {
                guard let cName = _dyld_get_image_name(index) else { continue }
                let name = String(cString: cName).lowercased()
                if hookMarkers.contains(where: { name.contains($0) }) {
                    details.append("Suspicious library loaded: \(name)")
                    return true
                }
            }
        #endif
        return false
    }
}
