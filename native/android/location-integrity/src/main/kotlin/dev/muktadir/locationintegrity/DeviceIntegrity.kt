package dev.muktadir.locationintegrity

import org.json.JSONArray
import org.json.JSONObject

/** Results of the device checks. */
public data class DeviceIntegrity @JvmOverloads constructor(
    /** Rooted (Android) or jailbroken (iOS). */
    val isRooted: Boolean = false,
    /** Running on an emulator or simulator. */
    val isEmulator: Boolean = false,
    /** Developer options enabled. */
    val isDeveloperMode: Boolean = false,
    /** A debugger is attached. */
    val isDebuggerAttached: Boolean = false,
    /** A hooking framework such as Frida or Xposed was detected. */
    val isHooked: Boolean = false,
    /** Installed fake-GPS apps found. */
    val spoofingApps: List<String> = emptyList(),
    /** Fake-GPS apps currently selected as the mock location app. */
    val activeMockApps: List<String> = emptyList(),
    /** Automatic date and time is off. */
    val isAutoTimeDisabled: Boolean = false,
    /** Explanations of what was found. */
    val details: List<String> = emptyList(),
    /** `false` when the checks could not run. */
    val available: Boolean = true,
) {
    /** Converts the flags into weighted findings, in a fixed order. */
    public fun toFindings(config: IntegrityConfig): List<IntegrityFinding> {
        if (!available) return emptyList()
        val detailText = if (details.isEmpty()) "" else " (${details.joinToString("; ")})"
        fun f(signal: IntegritySignal, message: String) =
            IntegrityFinding(signal, message, config.weightOf(signal))
        return buildList {
            if (isRooted) add(f(IntegritySignal.rootedDevice, "Device is rooted or jailbroken$detailText"))
            if (isEmulator) add(f(IntegritySignal.emulator, "Running on an emulator or simulator"))
            if (isHooked) add(f(IntegritySignal.hookingFramework, "Hooking framework detected$detailText"))
            if (activeMockApps.isNotEmpty()) {
                add(f(IntegritySignal.mockAppActive, "Selected as mock location app: ${activeMockApps.joinToString(", ")}"))
            }
            if (spoofingApps.isNotEmpty()) {
                add(f(IntegritySignal.spoofingAppInstalled, "Fake GPS apps installed: ${spoofingApps.joinToString(", ")}"))
            }
            if (isDebuggerAttached) add(f(IntegritySignal.debuggerAttached, "A debugger is attached"))
            if (isDeveloperMode) add(f(IntegritySignal.developerMode, "Developer options are enabled"))
            if (isAutoTimeDisabled) add(f(IntegritySignal.autoTimeDisabled, "Automatic date and time is turned off"))
        }
    }

    /** JSON form, the same as the Flutter package's. */
    public fun toJson(): JSONObject = JSONObject().apply {
        put("available", available)
        put("isRooted", isRooted)
        put("isEmulator", isEmulator)
        put("isDeveloperMode", isDeveloperMode)
        put("isDebuggerAttached", isDebuggerAttached)
        put("isHooked", isHooked)
        put("isAutoTimeDisabled", isAutoTimeDisabled)
        put("spoofingApps", JSONArray(spoofingApps))
        put("activeMockApps", JSONArray(activeMockApps))
        put("details", JSONArray(details))
    }

    public companion object {
        /** Result used when the checks cannot run. */
        @JvmField
        public val UNAVAILABLE: DeviceIntegrity = DeviceIntegrity(available = false)
    }
}
