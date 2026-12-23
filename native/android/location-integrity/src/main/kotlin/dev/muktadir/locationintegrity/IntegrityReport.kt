package dev.muktadir.locationintegrity

import org.json.JSONArray
import org.json.JSONObject

/** The result of verifying one location sample. */
public class IntegrityReport(
    /** Everything suspicious that was found. */
    public val findings: List<IntegrityFinding>,
    /** Sum of finding weights, clamped to 0–100. */
    public val riskScore: Int,
    /** [riskScore] mapped to a level using the configured thresholds. */
    public val riskLevel: RiskLevel,
    /**
     * Whether the sample was inside the geofence, or `null` when none was
     * given. Being outside is a business rule, so it does not affect the score.
     */
    public val insideGeofence: Boolean? = null,
    /** Device check results, or `null` when they were skipped. */
    public val device: DeviceIntegrity? = null,
    /** The sample that was verified. */
    public val sample: LocationSample? = null,
    /** When the check ran, in milliseconds since the epoch, by trusted time if synced. */
    public val checkedAtMillis: Long? = null,
) {
    /** `true` when [riskLevel] is low. */
    public val isTrusted: Boolean get() = riskLevel == RiskLevel.low

    /** Whether a finding for [signal] is present. */
    public fun has(signal: IntegritySignal): Boolean = findings.any { it.signal == signal }

    /** The reasons behind the score, most serious first. */
    public val reasons: List<String>
        get() = findings.withIndex()
            .sortedWith(compareByDescending<IndexedValue<IntegrityFinding>> { it.value.weight }.thenBy { it.index })
            .map { it.value.message }

    /** One line for logs or a supervisor screen. */
    public val summary: String
        get() {
            val level = when (riskLevel) {
                RiskLevel.low -> "Low risk"
                RiskLevel.medium -> "Medium risk"
                RiskLevel.high -> "High risk"
            }
            val why = reasons
            return if (why.isEmpty()) {
                "$level ($riskScore/100): no problems found"
            } else {
                "$level ($riskScore/100): ${why.joinToString("; ")}"
            }
        }

    /**
     * JSON form, the same schema as the Flutter package, for audit logs and
     * `location_integrity_server`.
     */
    public fun toJson(): JSONObject = JSONObject().apply {
        put("schemaVersion", SCHEMA_VERSION)
        put("riskScore", riskScore)
        put("riskLevel", riskLevel.name)
        put("trusted", isTrusted)
        insideGeofence?.let { put("insideGeofence", it) }
        checkedAtMillis?.let { put("checkedAt", Iso8601.format(it)) }
        sample?.let { put("sample", it.toJson()) }
        put("findings", JSONArray(findings.map { it.toJson() }))
        device?.let { put("device", it.toJson()) }
    }

    override fun toString(): String =
        "IntegrityReport(score: $riskScore, level: ${riskLevel.name}, " +
            "insideGeofence: $insideGeofence, findings: $findings)"

    public companion object {
        /** Version of the [toJson] format. */
        public const val SCHEMA_VERSION: Int = 1

        /** Builds a report, summing finding weights into a 0–100 score. */
        @JvmStatic
        @JvmOverloads
        public fun fromFindings(
            findings: List<IntegrityFinding>,
            config: IntegrityConfig = IntegrityConfig(),
            insideGeofence: Boolean? = null,
            device: DeviceIntegrity? = null,
            sample: LocationSample? = null,
            checkedAtMillis: Long? = null,
        ): IntegrityReport {
            val score = findings.sumOf { it.weight }.coerceIn(0, 100)
            return IntegrityReport(
                findings = findings.toList(),
                riskScore = score,
                riskLevel = config.levelFor(score),
                insideGeofence = insideGeofence,
                device = device,
                sample = sample,
                checkedAtMillis = checkedAtMillis,
            )
        }
    }
}
