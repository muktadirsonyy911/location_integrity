package dev.muktadir.locationintegrity

import android.location.Location
import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Runs the real device checks and threading on a device or emulator. */
@RunWith(AndroidJUnit4::class)
class DeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun deviceChecksRun() {
        val device = DeviceChecker(context).check()
        println("DeviceIntegrity: $device")
        assertTrue(device.available)
    }

    @Test
    fun emulatorIsDetectedOnAnEmulator() {
        val expect = InstrumentationRegistry.getArguments().getString("expectEmulator") ?: return
        assertEquals(expect.toBoolean(), DeviceChecker(context).check().isEmulator)
    }

    @Test
    fun sampleFromAndroidLocation() {
        val location = Location("gps").apply {
            latitude = 23.8103
            longitude = 90.4125
            accuracy = 8f
            time = System.currentTimeMillis()
            speed = 3f
            speedAccuracyMetersPerSecond = 0.5f
        }
        val sample = LocationSample.fromLocation(location)
        assertEquals(23.8103, sample.latitude, 0.0)
        assertEquals(8.0, sample.accuracy!!, 0.0)
        assertEquals(3.0, sample.speed!!, 0.0)
        assertEquals(false, sample.isMocked)

        // Without a measured speed accuracy, speed is not trusted.
        val noSpeedAccuracy = Location("gps").apply { time = 1; speed = 3f }
        assertEquals(null, LocationSample.fromLocation(noSpeedAccuracy).speed)
    }

    @Test
    fun verifyAsyncDeliversOnTheMainThread() {
        val integrity = LocationIntegrity(context)
        val latch = CountDownLatch(1)
        var report: IntegrityReport? = null
        var onMain = false
        integrity.verifyAsync(
            LocationSample(23.8103, 90.4125, System.currentTimeMillis(), 8.0),
            null,
            object : Callback<IntegrityReport> {
                override fun onSuccess(result: IntegrityReport) {
                    report = result
                    onMain = Looper.myLooper() == Looper.getMainLooper()
                    latch.countDown()
                }

                override fun onError(error: Exception) = throw error
            },
        )
        assertTrue(latch.await(10, TimeUnit.SECONDS))
        assertTrue(onMain)
        assertTrue(report!!.device!!.available)
        println("Report: ${report!!.summary}")
    }

    @Test
    fun checkInWithoutPlayIntegrityProjectFallsBack() {
        // Project number 1 is not linked to this app, so Play Integrity refuses.
        val integrity = LocationIntegrity(context, IntegrityConfig(), AttestationOptions(1L) { "nonce" })
        val checkIn = integrity.checkIn(LocationSample(23.8103, 90.4125, System.currentTimeMillis(), 8.0))
        println("CheckIn: $checkIn, error: ${checkIn.attestationError}")
        assertFalse(checkIn.isAttested)
        assertEquals("none", checkIn.toJson().getString("platform"))
    }
}
