package dev.muktadir.locationintegrity

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.time.Instant
import kotlin.math.abs

/**
 * Runs spec/test-vectors.json, generated from the Dart reference
 * implementation. Kotlin must produce exactly the same findings, messages,
 * scores and geofence results.
 */
class SpecVectorsTest {
    private val vectors = JSONObject(File(System.getProperty("vectors")!!).readText())

    private fun millis(iso: String) = Instant.parse(iso).toEpochMilli()

    private fun JSONObject.optDouble(key: String): Double? = if (has(key)) getDouble(key) else null

    private fun sample(json: JSONObject) = LocationSample(
        latitude = json.getDouble("lat"),
        longitude = json.getDouble("lng"),
        timestampMillis = millis(json.getString("timestamp")),
        accuracy = json.optDouble("accuracy"),
        isMocked = if (json.has("isMocked")) json.getBoolean("isMocked") else null,
        speed = json.optDouble("speed"),
    )

    private fun config(json: JSONObject): IntegrityConfig {
        var c = IntegrityConfig()
        for (key in json.keys()) {
            c = when (key) {
                "weights" -> {
                    val w = json.getJSONObject(key)
                    c.copy(weights = w.keys().asSequence().associate { IntegritySignal.valueOf(it) to w.getInt(it) })
                }
                "maxSpeedKmh" -> c.copy(maxSpeedKmh = json.getDouble(key))
                "minImpossibleTravelMeters" -> c.copy(minImpossibleTravelMeters = json.getDouble(key))
                "repeatedCoordinateCount" -> c.copy(repeatedCoordinateCount = json.getInt(key))
                "historySize" -> c.copy(historySize = json.getInt(key))
                "mediumRiskThreshold" -> c.copy(mediumRiskThreshold = json.getInt(key))
                "highRiskThreshold" -> c.copy(highRiskThreshold = json.getInt(key))
                "syntheticWindow" -> c.copy(syntheticWindow = json.getInt(key))
                "maxSampleAgeSeconds" -> c.copy(maxSampleAgeMillis = json.getLong(key) * 1000)
                "maxClockSkewSeconds" -> c.copy(maxClockSkewMillis = json.getLong(key) * 1000)
                else -> error("Unknown config key in vectors: $key")
            }
        }
        return c
    }

    private fun coordinate(json: JSONObject) = GeoCoordinate(json.getDouble("lat"), json.getDouble("lng"))

    private fun geofence(json: JSONObject): Geofence = when (json.getString("type")) {
        "circle" -> CircularGeofence(coordinate(json.getJSONObject("center")), json.getDouble("radiusMeters"))
        else -> {
            val v = json.getJSONArray("vertices")
            PolygonGeofence((0 until v.length()).map { coordinate(v.getJSONObject(it)) })
        }
    }

    private fun findings(list: List<IntegrityFinding>) =
        list.map { "${it.signal.name}|${it.weight}|${it.message}" }

    private fun expectedFindings(array: JSONArray) = (0 until array.length()).map {
        val f = array.getJSONObject(it)
        "${f.getString("signal")}|${f.getInt("weight")}|${f.getString("message")}"
    }

    @Test
    fun defaultWeightsMatch() {
        val weights = vectors.getJSONObject("defaults").getJSONObject("weights")
        assertEquals(weights.length(), IntegritySignal.entries.size)
        for (signal in IntegritySignal.entries) {
            assertEquals(signal.name, weights.getInt(signal.name), signal.defaultWeight)
        }
    }

    @Test
    fun analyzerMatchesReference() {
        val problems = mutableListOf<String>()
        val cases = vectors.getJSONArray("analyzer")
        for (c in 0 until cases.length()) {
            val case = cases.getJSONObject(c)
            val config = config(case.getJSONObject("config"))
            val analyzer = LocationAnalyzer(config)
            val steps = case.getJSONArray("steps")
            for (s in 0 until steps.length()) {
                val step = steps.getJSONObject(s)
                val where = "${case.getString("name")} / step ${s + 1}"
                val sample = sample(step.getJSONObject("sample"))
                val found = analyzer.analyze(sample, millis(step.getString("now")))
                val expect = step.getJSONObject("expect")

                val inside = if (step.has("geofence")) {
                    val tolerance = minOf(sample.accuracy ?: 0.0, config.maxGeofenceToleranceMeters)
                    geofence(step.getJSONObject("geofence")).contains(sample.coordinate, tolerance)
                } else {
                    null
                }
                val report = IntegrityReport.fromFindings(found, config, inside)

                fun check(what: String, expected: Any?, actual: Any?) {
                    if (expected != actual) problems += "$where: $what\n  expected: $expected\n  actual:   $actual"
                }
                check("findings", expectedFindings(expect.getJSONArray("findings")), findings(found))
                check("riskScore", expect.getInt("riskScore"), report.riskScore)
                check("riskLevel", expect.getString("riskLevel"), report.riskLevel.name)
                check("summary", expect.getString("summary"), report.summary)
                check("insideGeofence", if (expect.has("insideGeofence")) expect.getBoolean("insideGeofence") else null, inside)
            }
        }
        if (problems.isNotEmpty()) fail("${problems.size} mismatches:\n" + problems.joinToString("\n"))
    }

    @Test
    fun deviceFindingsMatchReference() {
        val cases = vectors.getJSONObject("device").getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val d = case.getJSONObject("device")
            fun strings(key: String) = d.getJSONArray(key).let { a -> (0 until a.length()).map { a.getString(it) } }
            val device = DeviceIntegrity(
                isRooted = d.getBoolean("isRooted"),
                isEmulator = d.getBoolean("isEmulator"),
                isDeveloperMode = d.getBoolean("isDeveloperMode"),
                isDebuggerAttached = d.getBoolean("isDebuggerAttached"),
                isHooked = d.getBoolean("isHooked"),
                spoofingApps = strings("spoofingApps"),
                activeMockApps = strings("activeMockApps"),
                isAutoTimeDisabled = d.getBoolean("isAutoTimeDisabled"),
                details = strings("details"),
                available = d.getBoolean("available"),
            )
            assertEquals(
                case.getString("name"),
                expectedFindings(case.getJSONArray("expect")),
                findings(device.toFindings(IntegrityConfig())),
            )
        }
    }

    @Test
    fun geoMathMatchesReference() {
        val geo = vectors.getJSONObject("geoMath")
        val tolerance = geo.getDouble("tolerance")
        val cases = geo.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val a = coordinate(case.getJSONObject("a"))
            val b = coordinate(case.getJSONObject("b"))
            val distance = GeoMath.haversineMeters(a, b)
            val bearing = GeoMath.bearingDegrees(a, b)
            if (abs(distance - case.getDouble("distanceMeters")) > tolerance) fail("distance $a → $b: $distance")
            if (abs(bearing - case.getDouble("bearingDegrees")) > tolerance) fail("bearing $a → $b: $bearing")
        }
    }
}
