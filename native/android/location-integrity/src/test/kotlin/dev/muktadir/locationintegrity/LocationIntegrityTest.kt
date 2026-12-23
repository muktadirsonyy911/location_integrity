package dev.muktadir.locationintegrity

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.MessageDigest

class LocationIntegrityTest {
    private val t0 = 1_767_258_000_000L // 2026-01-01T09:00:00Z
    private var now = t0
    private var deviceRuns = 0
    private var device = DeviceIntegrity()

    private class FakeTokens : TokenSource {
        var failNextWith: Int? = null
        var resets = 0
        var lastHash: String? = null
        override fun token(cloudProjectNumber: Long, requestHash: String): String {
            failNextWith?.let { failNextWith = null; throw AttestationException(AttestationErrorCode.failed, "x", it) }
            lastHash = requestHash
            return "token-for-$requestHash"
        }
        override fun reset() { resets++ }
    }

    private val tokens = FakeTokens()

    private fun integrity(
        config: IntegrityConfig = IntegrityConfig(),
        attestation: AttestationOptions? = null,
    ) = LocationIntegrity(
        config = config,
        attestation = attestation,
        deviceCheck = { deviceRuns++; device },
        attestorFactory = { ReportAttestor(it, tokens) },
        clock = { now },
    )

    private fun sample(lat: Double = 23.8103, at: Long = t0, accuracy: Double? = 8.0) =
        LocationSample(lat, 90.4125, at, accuracy)

    @Test
    fun cleanSampleIsTrusted() {
        val report = integrity().verify(sample())
        assertTrue(report.isTrusted)
        assertEquals(0, report.riskScore)
        assertEquals("Low risk (0/100): no problems found", report.summary)
        assertEquals(t0, report.checkedAtMillis)
    }

    @Test
    fun deviceFindingsAreAddedAndCached() {
        device = DeviceIntegrity(isRooted = true, details = listOf("su found"))
        val li = integrity()
        val report = li.verify(sample())
        assertTrue(report.has(IntegritySignal.rootedDevice))
        assertEquals(30, report.riskScore)
        li.verify(sample(at = t0 + 10_000))
        assertEquals(1, deviceRuns)
        now += 301_000
        li.verify(sample(at = now))
        assertEquals(2, deviceRuns)
        li.checkDevice(forceRefresh = true)
        assertEquals(3, deviceRuns)
    }

    @Test
    fun deviceChecksCanBeSkipped() {
        val report = integrity().verify(sample(), includeDeviceChecks = false)
        assertNull(report.device)
        assertEquals(0, deviceRuns)
    }

    @Test
    fun failingDeviceCheckIsUnavailableNotACrash() {
        val li = LocationIntegrity(IntegrityConfig(), null, { error("boom") }, { ReportAttestor(it, tokens) }, { now })
        val d = li.checkDevice()
        assertFalse(d.available)
        assertEquals(listOf("Device check failed: boom"), d.details)
    }

    @Test
    fun deviceClockBehindTrustedTimeIsFlagged() {
        val li = integrity()
        li.syncTrustedTime(t0 + 45 * 60_000) // device clock set back 45 minutes
        val report = li.verify(sample(), includeDeviceChecks = false)
        val f = report.findings.single()
        assertEquals(IntegritySignal.clockTampering, f.signal)
        assertEquals("Device clock is 45.0 min behind trusted server time", f.message)
        assertEquals(t0 + 45 * 60_000, report.checkedAtMillis)
    }

    @Test
    fun geofenceUsesAccuracyAsTolerance() {
        val office = CircularGeofence(GeoCoordinate(23.8103, 90.4125), 100.0)
        val li = integrity()
        // ~111 m north: outside by 11 m, forgiven by 20 m accuracy.
        assertEquals(true, li.verify(sample(lat = 23.8113, accuracy = 20.0), office, false).insideGeofence)
        li.reset()
        assertEquals(false, li.verify(sample(lat = 23.8113, accuracy = 5.0), office, false).insideGeofence)
    }

    @Test
    fun checkInWithoutAttestationIsMarkedNotConfigured() {
        val checkIn = integrity().checkIn(sample())
        assertFalse(checkIn.isAttested)
        val json = checkIn.toJson()
        assertEquals("none", json.getString("platform"))
        assertEquals("notConfigured", json.getString("reason"))
        assertEquals(0, json.getJSONObject("report").getInt("riskScore"))
    }

    @Test
    fun checkInBindsTheReportAndNonce() {
        val li = integrity(attestation = AttestationOptions(123L) { "nonce-1" })
        val checkIn = li.checkIn(sample())
        assertTrue(checkIn.isAttested)
        val json = checkIn.toJson()
        assertEquals("playIntegrity", json.getString("platform"))

        val payload = json.getString("payload")
        val parsed = JSONObject(payload)
        assertEquals("nonce-1", parsed.getString("nonce"))
        assertEquals(1, parsed.getJSONObject("report").getInt("schemaVersion"))

        val digest = MessageDigest.getInstance("SHA-256").digest(payload.toByteArray())
        val expected = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
        assertEquals(expected, json.getString("requestHash"))
        assertEquals("token-for-$expected", json.getString("token"))
    }

    @Test
    fun expiredProviderIsPreparedAgainOnce() {
        tokens.failNextWith = ReportAttestor.PROVIDER_INVALID
        val checkIn = integrity(attestation = AttestationOptions(123L) { "n" }).checkIn(sample())
        assertTrue(checkIn.isAttested)
        assertEquals(1, tokens.resets)
    }

    @Test
    fun attestationFailureStillReturnsTheReport() {
        tokens.failNextWith = -100
        val checkIn = integrity(attestation = AttestationOptions(123L) { "n" }).checkIn(sample())
        assertFalse(checkIn.isAttested)
        assertEquals(AttestationErrorCode.failed, checkIn.attestationError!!.code)
        assertEquals("failed", checkIn.toJson().getString("reason"))
    }

    @Test
    fun base64UrlMatchesTheJdk() {
        for (size in 0..40) {
            val bytes = ByteArray(size) { (it * 37 + size).toByte() }
            assertEquals(
                java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(bytes),
                base64Url(bytes),
            )
        }
    }

    @Test
    fun reportJsonHasTheSharedSchema() {
        device = DeviceIntegrity(isEmulator = true)
        val json = integrity().verify(sample().copy(isMocked = true, speed = 1.5)).toJson()
        assertEquals(setOf("schemaVersion", "riskScore", "riskLevel", "trusted", "checkedAt", "sample", "findings", "device"), json.keys().asSequence().toSet())
        assertEquals("2026-01-01T09:00:00.000Z", json.getString("checkedAt"))
        val s = json.getJSONObject("sample")
        assertEquals("2026-01-01T09:00:00.000Z", s.getString("timestamp"))
        assertEquals(true, s.getBoolean("isMocked"))
        assertEquals(1.5, s.getDouble("speed"), 0.0)
        assertEquals(100, json.getInt("riskScore"))
    }
}
