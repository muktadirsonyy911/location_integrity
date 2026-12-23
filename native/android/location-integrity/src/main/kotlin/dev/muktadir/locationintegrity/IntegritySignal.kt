package dev.muktadir.locationintegrity

import org.json.JSONObject

/** Something suspicious found while verifying a location. */
public enum class IntegritySignal(
    /** How much this signal adds to the risk score unless overridden. */
    public val defaultWeight: Int,
) {
    /** The platform reported the fix as coming from a mock provider. */
    mockLocation(60),

    /** The distance from the previous sample needs an impossible speed. */
    impossibleSpeed(50),

    /** The sample's timestamp is earlier than the previous sample's. */
    timeTravel(40),

    /** The device clock disagrees with the fix or with trusted server time. */
    clockTampering(40),

    /** The position moved fast but the measured speed stayed near zero. */
    speedMismatch(35),

    /** Near-constant speed in a near-perfect straight line (joystick apps). */
    syntheticMovement(25),

    /** The sample is older than the configured maximum age. */
    staleSample(15),

    /** The exact same coordinates repeated many times; real GPS jitters. */
    repeatedCoordinates(25),

    /** Accuracy is implausibly precise for consumer GPS. */
    suspiciousAccuracy(20),

    /** Accuracy is too poor to trust the position. */
    lowAccuracy(10),

    /** The device is rooted or jailbroken. */
    rootedDevice(30),

    /** The app is running on an emulator or simulator. */
    emulator(40),

    /** A hooking framework such as Frida or Xposed was detected. */
    hookingFramework(50),

    /** A known fake-GPS app is installed. */
    spoofingAppInstalled(30),

    /** A fake-GPS app is selected as the mock location app. */
    mockAppActive(55),

    /** Automatic date and time is turned off. */
    autoTimeDisabled(10),

    /** A debugger is attached to the app. */
    debuggerAttached(20),

    /** Developer options are enabled (weak signal on its own). */
    developerMode(5),
}

/** Overall assessment of a report's risk score. */
public enum class RiskLevel { low, medium, high }

/** One suspicious finding with a human-readable explanation. */
public data class IntegrityFinding(
    val signal: IntegritySignal,
    val message: String,
    val weight: Int,
) {
    /** JSON form: signal name, weight and message. */
    public fun toJson(): JSONObject =
        JSONObject().put("signal", signal.name).put("weight", weight).put("message", message)

    override fun toString(): String = "${signal.name} (+$weight): $message"
}
