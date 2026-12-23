package dev.muktadir.locationintegrity

import android.app.AppOpsManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Debug
import android.provider.Settings
import java.io.File

/**
 * Device integrity checks: root, emulator, hooking frameworks, debugger,
 * developer options, fake-GPS apps (installed and selected as the mock
 * location app) and automatic time.
 *
 * All checks are heuristics: a determined attacker can hide from them. They
 * read files and system services, so call [check] off the main thread.
 */
public class DeviceChecker(context: Context) {
    private val context: Context = context.applicationContext ?: context
    private val details = mutableListOf<String>()

    /**
     * Runs every check. On Android 11+ only packages declared in a `<queries>`
     * element are visible; the defaults are declared by this library.
     */
    @Synchronized
    @JvmOverloads
    public fun check(spoofingPackages: List<String> = defaultSpoofingPackages): DeviceIntegrity {
        details.clear()
        val rooted = isRooted()
        val emulator = isEmulator()
        val developerMode = isDeveloperMode()
        val debugger = isDebuggerAttached()
        val hooked = isHooked()
        val spoofing = spoofingPackages.filter { isInstalled(it) }
        val activeMock = spoofing.filter { isSelectedMockApp(it) }
        val autoTimeOff = isAutoTimeDisabled()
        return DeviceIntegrity(
            isRooted = rooted,
            isEmulator = emulator,
            isDeveloperMode = developerMode,
            isDebuggerAttached = debugger,
            isHooked = hooked,
            spoofingApps = spoofing,
            activeMockApps = activeMock,
            isAutoTimeDisabled = autoTimeOff,
            details = details.toList(),
        )
    }

    // ---- Root ---------------------------------------------------------------

    private val suPaths = listOf(
        "/system/bin/su", "/system/xbin/su", "/sbin/su", "/system/su",
        "/system/bin/.ext/su", "/system/usr/we-need-root/su",
        "/data/local/su", "/data/local/bin/su", "/data/local/xbin/su",
        "/su/bin/su", "/system/app/Superuser.apk",
    )

    private val magiskPaths = listOf("/sbin/.magisk", "/data/adb/magisk", "/cache/.disable_magisk")

    /** Declared in this library's AndroidManifest `<queries>`. */
    private val rootManagerPackages = listOf(
        "com.topjohnwu.magisk",
        "eu.chainfire.supersu",
        "com.koushikdutta.superuser",
        "com.noshufou.android.su",
    )

    private fun isRooted(): Boolean {
        var rooted = false
        (suPaths + magiskPaths).filter { File(it).exists() }.forEach {
            details.add("Root artifact found: $it")
            rooted = true
        }
        if (Build.TAGS?.contains("test-keys") == true) {
            details.add("Build is signed with test-keys")
            rooted = true
        }
        rootManagerPackages.filter { isInstalled(it) }.forEach {
            details.add("Root manager installed: $it")
            rooted = true
        }
        return rooted
    }

    // ---- Emulator -----------------------------------------------------------

    private fun isEmulator(): Boolean {
        val traits = mapOf(
            "fingerprint" to (Build.FINGERPRINT.startsWith("generic") ||
                Build.FINGERPRINT.startsWith("unknown") ||
                Build.FINGERPRINT.contains("emulator")),
            "model" to (Build.MODEL.contains("google_sdk") ||
                Build.MODEL.contains("Emulator") ||
                Build.MODEL.contains("Android SDK built for")),
            "manufacturer" to Build.MANUFACTURER.contains("Genymotion"),
            "hardware" to (Build.HARDWARE == "goldfish" ||
                Build.HARDWARE == "ranchu" ||
                Build.HARDWARE.contains("vbox")),
            "product" to (Build.PRODUCT.contains("sdk_gphone") ||
                Build.PRODUCT == "sdk" ||
                Build.PRODUCT.contains("emulator") ||
                Build.PRODUCT.contains("vbox86p")),
            "brand+device" to (Build.BRAND.startsWith("generic") &&
                Build.DEVICE.startsWith("generic")),
        )
        val hits = traits.filterValues { it }.keys
        if (hits.isNotEmpty()) details.add("Emulator traits: ${hits.joinToString()}")
        return hits.isNotEmpty()
    }

    // ---- Developer options & debugger --------------------------------------

    private fun isDeveloperMode(): Boolean {
        val resolver = context.contentResolver
        val devOptions = Settings.Global.getInt(
            resolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1
        val adb = Settings.Global.getInt(resolver, Settings.Global.ADB_ENABLED, 0) == 1
        if (adb) details.add("USB debugging is enabled")
        return devOptions || adb
    }

    private fun isDebuggerAttached(): Boolean {
        val attached = Debug.isDebuggerConnected() || Debug.waitingForDebugger()
        if (attached) details.add("Java debugger attached")
        return attached
    }

    // ---- Hooking frameworks -------------------------------------------------

    private val hookMarkers = listOf("frida", "gum-js-loop", "xposed", "liblspd", "substrate")

    private fun isHooked(): Boolean {
        var hooked = false
        try {
            File("/proc/self/maps").useLines { lines ->
                lines.firstOrNull { line ->
                    hookMarkers.any { line.contains(it, ignoreCase = true) }
                }?.let {
                    details.add("Suspicious library mapped: ${it.trim().substringAfterLast(' ')}")
                    hooked = true
                }
            }
        } catch (e: Exception) {
            // /proc may be unreadable on some ROMs; treat as not detected.
        }
        try {
            Class.forName("de.robv.android.xposed.XposedBridge")
            details.add("Xposed framework classes are loadable")
            hooked = true
        } catch (e: ClassNotFoundException) {
            // Not present.
        }
        return hooked
    }

    // ---- Mock location app & clock ----------------------------------------

    /**
     * Whether [packageName] is the app chosen under Developer options →
     * "Select mock location app". Only that app can feed fake positions, so
     * this is much stronger than the app merely being installed.
     */
    private fun isSelectedMockApp(packageName: String): Boolean = try {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val uid = context.packageManager.getApplicationInfo(packageName, 0).uid
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION, uid, packageName)
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION, uid, packageName)
        }
        (mode == AppOpsManager.MODE_ALLOWED).also {
            if (it) details.add("Selected as mock location app: $packageName")
        }
    } catch (e: Exception) {
        // Not visible, or the ROM restricts AppOps reads: treat as not selected.
        false
    }

    private fun isAutoTimeDisabled(): Boolean {
        val off = Settings.Global.getInt(
            context.contentResolver, Settings.Global.AUTO_TIME, 1) == 0
        if (off) details.add("Automatic date and time is off")
        return off
    }

    // ---- Package lookup -----------------------------------------------------

    /**
     * On Android 11+ this only sees packages declared in a `<queries>`
     * element (this library's manifest or the host app's).
     */
    private fun isInstalled(packageName: String): Boolean = try {
        val pm = context.packageManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(packageName, 0)
        }
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }
}
