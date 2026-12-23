package dev.muktadir.locationintegrity

import android.content.Context
import com.google.android.gms.tasks.Tasks
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityException
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import com.google.android.play.core.integrity.model.StandardIntegrityErrorCode
import org.json.JSONObject
import java.security.MessageDigest
import java.util.concurrent.ExecutionException

/** Why attestation failed. */
public enum class AttestationErrorCode {
    /** No Play Integrity on this device (no Play Store or Play services). */
    unsupported,

    /** A temporary problem (network, Play services busy); retry later. */
    transient,

    /** The service refused or failed. */
    failed,
}

/** Thrown when an attestation step fails. */
public class AttestationException(
    public val code: AttestationErrorCode,
    message: String,
    /** Play Integrity's `StandardIntegrityErrorCode`, when available. */
    public val platformCode: Int? = null,
    cause: Throwable? = null,
) : Exception(message, cause) {
    override fun toString(): String =
        "AttestationException(${code.name}: $message${platformCode?.let { ", platformCode: $it" } ?: ""})"
}

/**
 * A report bound to a server nonce and signed by Play Integrity. Send [toJson]
 * to your server: `location_integrity_server` (Dart) or the verifier Docker
 * service checks it.
 */
public class AttestedReport(
    /** The report that was attested. */
    public val report: IntegrityReport,
    /** The exact JSON text that was hashed: `{"nonce": ..., "report": ...}`. */
    public val payload: String,
    /** base64url SHA-256 of [payload], without padding. */
    public val requestHash: String,
    /** The Play Integrity token. */
    public val token: String,
) {
    /** The body your server expects, as the Flutter package sends it. */
    public fun toJson(): JSONObject = JSONObject()
        .put("platform", "playIntegrity")
        .put("payload", payload)
        .put("requestHash", requestHash)
        .put("token", token)
}

/**
 * Binds reports to Play Integrity standard tokens. The token provider is
 * prepared once and reused. Calls block, so use a background thread.
 */
public class ReportAttestor internal constructor(
    private val cloudProjectNumber: Long,
    private val tokens: TokenSource,
) {
    /** Creates an attestor for your Google Cloud project number. */
    public constructor(context: Context, cloudProjectNumber: Long) :
        this(cloudProjectNumber, PlayIntegrityTokenSource(context))

    /** Attests [report] for the single-use [nonce] your server issued. */
    @Throws(AttestationException::class)
    public fun attest(report: IntegrityReport, nonce: String): AttestedReport {
        val payload = JSONObject().put("nonce", nonce).put("report", report.toJson()).toString()
        val requestHash = requestHash(payload)
        val token = try {
            tokens.token(cloudProjectNumber, requestHash)
        } catch (e: AttestationException) {
            // The provider expires; prepare a new one once and retry.
            if (e.platformCode != PROVIDER_INVALID) throw e
            tokens.reset()
            tokens.token(cloudProjectNumber, requestHash)
        }
        return AttestedReport(report, payload, requestHash, token)
    }

    internal companion object {
        /** `StandardIntegrityErrorCode.INTEGRITY_TOKEN_PROVIDER_INVALID`. */
        const val PROVIDER_INVALID = -19

        fun requestHash(payload: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(payload.toByteArray(Charsets.UTF_8))
            return base64Url(digest)
        }
    }
}

/** base64url without padding; works on every API level and in JVM tests. */
internal fun base64Url(bytes: ByteArray): String {
    val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    val out = StringBuilder((bytes.size * 4 + 2) / 3)
    var i = 0
    while (i < bytes.size) {
        val b0 = bytes[i].toInt() and 0xff
        val b1 = if (i + 1 < bytes.size) bytes[i + 1].toInt() and 0xff else 0
        val b2 = if (i + 2 < bytes.size) bytes[i + 2].toInt() and 0xff else 0
        out.append(alphabet[b0 shr 2])
        out.append(alphabet[((b0 and 0x03) shl 4) or (b1 shr 4)])
        if (i + 1 < bytes.size) out.append(alphabet[((b1 and 0x0f) shl 2) or (b2 shr 6)])
        if (i + 2 < bytes.size) out.append(alphabet[b2 and 0x3f])
        i += 3
    }
    return out.toString()
}

/** Where tokens come from; replaced in tests. */
internal interface TokenSource {
    fun token(cloudProjectNumber: Long, requestHash: String): String
    fun reset()
}

internal class PlayIntegrityTokenSource(context: Context) : TokenSource {
    private val manager = IntegrityManagerFactory.createStandard(context.applicationContext ?: context)
    private var provider: StandardIntegrityTokenProvider? = null

    @Synchronized
    override fun token(cloudProjectNumber: Long, requestHash: String): String {
        val current = provider ?: await {
            manager.prepareIntegrityToken(
                PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(cloudProjectNumber).build(),
            )
        }.also { provider = it }
        return await {
            current.request(StandardIntegrityTokenRequest.builder().setRequestHash(requestHash).build())
        }.token()
    }

    @Synchronized
    override fun reset() {
        provider = null
    }

    private fun <T> await(task: () -> com.google.android.gms.tasks.Task<T>): T = try {
        Tasks.await(task())
    } catch (e: ExecutionException) {
        throw wrap(e.cause ?: e)
    } catch (e: IllegalStateException) {
        // Tasks.await on the main thread.
        throw AttestationException(AttestationErrorCode.failed, "Call attestation off the main thread", cause = e)
    }

    private fun wrap(e: Throwable): AttestationException {
        val code = (e as? StandardIntegrityException)?.errorCode
        val kind = when (code) {
            StandardIntegrityErrorCode.API_NOT_AVAILABLE,
            StandardIntegrityErrorCode.PLAY_STORE_NOT_FOUND,
            StandardIntegrityErrorCode.PLAY_SERVICES_NOT_FOUND,
            -> AttestationErrorCode.unsupported
            StandardIntegrityErrorCode.NETWORK_ERROR,
            StandardIntegrityErrorCode.TOO_MANY_REQUESTS,
            StandardIntegrityErrorCode.GOOGLE_SERVER_UNAVAILABLE,
            StandardIntegrityErrorCode.CLIENT_TRANSIENT_ERROR,
            StandardIntegrityErrorCode.INTERNAL_ERROR,
            -> AttestationErrorCode.transient
            else -> AttestationErrorCode.failed
        }
        return AttestationException(kind, e.message ?: "Play Integrity request failed", code, e)
    }
}
