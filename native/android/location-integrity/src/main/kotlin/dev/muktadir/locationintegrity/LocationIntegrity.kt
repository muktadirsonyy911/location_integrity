package dev.muktadir.locationintegrity

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.abs

/** Supplies a fresh single-use challenge from your server. Called on a background thread. */
public fun interface ChallengeProvider {
    @Throws(Exception::class)
    public fun getChallenge(): String
}

/** How [LocationIntegrity.checkIn] attests reports with Play Integrity. */
public class AttestationOptions(
    /** Your Google Cloud project number, linked to the app in Play Console. */
    public val cloudProjectNumber: Long,
    /** Fetches a nonce from your server, for example `GET /challenge`. */
    public val challengeProvider: ChallengeProvider,
)

/** The result of [LocationIntegrity.checkIn]. Send [toJson] to your server. */
public class CheckIn(
    /** The integrity report. */
    public val report: IntegrityReport,
    /** The attestation, or `null` when the report could not be attested. */
    public val attestation: AttestedReport? = null,
    /** Why it is not attested, or `null`. */
    public val attestationError: AttestationException? = null,
) {
    /** Whether the report carries a Play Integrity token. */
    public val isAttested: Boolean get() = attestation != null

    /**
     * The body to send to your server, the same as the Flutter package's:
     * the attested form, or `{"platform": "none", "reason": ..., "report": ...}`.
     */
    public fun toJson(): JSONObject = attestation?.toJson() ?: JSONObject()
        .put("platform", "none")
        .put("reason", attestationError?.code?.name ?: "notConfigured")
        .put("report", report.toJson())

    override fun toString(): String = "CheckIn(attested: $isAttested, ${report.summary})"
}

/** Receives a result on the main thread. */
public interface Callback<T> {
    /** Called with the result. */
    public fun onSuccess(result: T)

    /** Called when the work threw, for example your [ChallengeProvider]. */
    public fun onError(error: Exception)
}

/**
 * Detects fake GPS and tampered check-ins. Keep one instance per signed-in user.
 *
 * Kotlin:
 * ```
 * val integrity = LocationIntegrity(context)
 * val report = withContext(Dispatchers.IO) { integrity.verify(LocationSample.fromLocation(location)) }
 * ```
 *
 * Java:
 * ```
 * LocationIntegrity integrity = new LocationIntegrity(context);
 * integrity.verifyAsync(LocationSample.fromLocation(location), null, new Callback<IntegrityReport>() {
 *     public void onSuccess(IntegrityReport report) { ... }
 *     public void onError(Exception error) { ... }
 * });
 * ```
 *
 * [verify], [checkDevice] and [checkIn] block (device checks read files;
 * attestation uses the network), so call them on a background thread, or use
 * the `Async` variants.
 */
public class LocationIntegrity internal constructor(
    /** The configuration in use. */
    public val config: IntegrityConfig,
    private val attestation: AttestationOptions?,
    private val deviceCheck: (List<String>) -> DeviceIntegrity,
    private val attestorFactory: (Long) -> ReportAttestor,
    private val clock: () -> Long,
) {
    @JvmOverloads
    public constructor(
        context: Context,
        config: IntegrityConfig = IntegrityConfig(),
        attestation: AttestationOptions? = null,
    ) : this(
        config = config,
        attestation = attestation,
        deviceCheck = DeviceChecker(context)::check,
        attestorFactory = { project -> ReportAttestor(context, project) },
        clock = System::currentTimeMillis,
    )

    private val analyzer = LocationAnalyzer(config)
    private val lock = Any()
    private var cachedDevice: DeviceIntegrity? = null
    private var cachedAt = 0L
    private var trustedOffsetMillis: Long? = null
    private var attestor: ReportAttestor? = null

    /**
     * Records trusted time, normally from your server's response (for example
     * its `Date` header), so later checks detect a device clock changed by hand.
     */
    public fun syncTrustedTime(trustedNowMillis: Long) {
        synchronized(lock) { trustedOffsetMillis = trustedNowMillis - clock() }
    }

    /** How far the device clock is behind trusted time, or `null` before [syncTrustedTime]. */
    public val clockOffsetMillis: Long? get() = synchronized(lock) { trustedOffsetMillis }

    /** Runs the device checks, reusing a recent result unless [forceRefresh]. Never throws. */
    @JvmOverloads
    public fun checkDevice(forceRefresh: Boolean = false): DeviceIntegrity {
        val now = clock()
        synchronized(lock) {
            val cached = cachedDevice
            if (!forceRefresh && cached != null && now - cachedAt < config.deviceCheckCacheMillis) return cached
        }
        val result = try {
            deviceCheck(config.spoofingPackages)
        } catch (e: Exception) {
            DeviceIntegrity(available = false, details = listOf("Device check failed: ${e.message}"))
        }
        synchronized(lock) {
            cachedDevice = result
            cachedAt = now
        }
        return result
    }

    /** Verifies [sample]; pass a [geofence] to also check it is inside. Blocking. */
    @JvmOverloads
    public fun verify(
        sample: LocationSample,
        geofence: Geofence? = null,
        includeDeviceChecks: Boolean = true,
    ): IntegrityReport {
        val deviceNow = clock()
        val offset: Long?
        val findings: MutableList<IntegrityFinding>
        synchronized(lock) {
            findings = analyzer.analyze(sample, deviceNow).toMutableList()
            offset = trustedOffsetMillis
        }

        if (offset != null && abs(offset) > config.maxClockSkewMillis &&
            findings.none { it.signal == IntegritySignal.clockTampering }
        ) {
            val minutes = (abs(offset / 1000) / 60.0).fixed(1)
            findings += IntegrityFinding(
                IntegritySignal.clockTampering,
                "Device clock is $minutes min ${if (offset < 0) "ahead of" else "behind"} trusted server time",
                config.weightOf(IntegritySignal.clockTampering),
            )
        }

        val device = if (includeDeviceChecks) checkDevice().also { findings += it.toFindings(config) } else null

        val inside = geofence?.contains(
            sample.coordinate,
            minOf(sample.accuracy ?: 0.0, config.maxGeofenceToleranceMeters),
        )

        return IntegrityReport.fromFindings(
            findings,
            config,
            insideGeofence = inside,
            device = device,
            sample = sample,
            checkedAtMillis = deviceNow + (offset ?: 0),
        )
    }

    /**
     * Verifies [sample] and, when [AttestationOptions] were given, binds the
     * report to a Play Integrity token. If attestation is not possible the
     * report is still returned, unattested, with the reason. Blocking.
     *
     * @throws Exception when your [ChallengeProvider] throws.
     */
    @JvmOverloads
    @Throws(Exception::class)
    public fun checkIn(sample: LocationSample, geofence: Geofence? = null): CheckIn {
        val report = verify(sample, geofence)
        val options = attestation ?: return CheckIn(report)
        val attestor = synchronized(lock) {
            attestor ?: attestorFactory(options.cloudProjectNumber).also { attestor = it }
        }
        return try {
            CheckIn(report, attestor.attest(report, options.challengeProvider.getChallenge()))
        } catch (e: AttestationException) {
            CheckIn(report, attestationError = e)
        }
    }

    /** [verify] on a background thread; [callback] runs on the main thread. */
    @JvmOverloads
    public fun verifyAsync(
        sample: LocationSample,
        geofence: Geofence? = null,
        callback: Callback<IntegrityReport>,
    ) {
        runAsync(callback) { verify(sample, geofence) }
    }

    /** [checkIn] on a background thread; [callback] runs on the main thread. */
    @JvmOverloads
    public fun checkInAsync(sample: LocationSample, geofence: Geofence? = null, callback: Callback<CheckIn>) {
        runAsync(callback) { checkIn(sample, geofence) }
    }

    /** Clears the movement history and cached device result. Keeps the trusted time offset. */
    public fun reset() {
        synchronized(lock) {
            analyzer.reset()
            cachedDevice = null
        }
    }

    private fun <T> runAsync(callback: Callback<T>, work: () -> T) {
        executor.execute {
            try {
                val result = work()
                mainThread.post { callback.onSuccess(result) }
            } catch (e: Exception) {
                mainThread.post { callback.onError(e) }
            }
        }
    }

    private companion object {
        val executor: ExecutorService by lazy {
            Executors.newSingleThreadExecutor { r -> Thread(r, "location-integrity").apply { isDaemon = true } }
        }
        val mainThread: Handler by lazy { Handler(Looper.getMainLooper()) }
    }
}
