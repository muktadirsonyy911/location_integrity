package dev.muktadir.location_integrity

import android.content.Context
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityException
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import com.google.android.play.core.integrity.model.StandardIntegrityErrorCode
import io.flutter.plugin.common.MethodChannel

/**
 * Play Integrity standard requests. The provider is prepared once and reused;
 * each token is bound to a request hash computed on the Dart side.
 */
internal class PlayIntegrity(context: Context) {
    private val manager = IntegrityManagerFactory.createStandard(context)
    private var provider: StandardIntegrityTokenProvider? = null

    fun prepare(cloudProjectNumber: Long, result: MethodChannel.Result) {
        manager.prepareIntegrityToken(
            PrepareIntegrityTokenRequest.builder()
                .setCloudProjectNumber(cloudProjectNumber)
                .build()
        )
            .addOnSuccessListener {
                provider = it
                result.success(null)
            }
            .addOnFailureListener { reportError(it, result) }
    }

    fun requestToken(requestHash: String, result: MethodChannel.Result) {
        val current = provider
        if (current == null) {
            result.error("FAILED", "Play Integrity provider is not prepared",
                StandardIntegrityErrorCode.INTEGRITY_TOKEN_PROVIDER_INVALID)
            return
        }
        current.request(
            StandardIntegrityTokenRequest.builder()
                .setRequestHash(requestHash)
                .build()
        )
            .addOnSuccessListener { result.success(it.token()) }
            .addOnFailureListener { reportError(it, result) }
    }

    private fun reportError(e: Exception, result: MethodChannel.Result) {
        val code = (e as? StandardIntegrityException)?.errorCode
        val kind = when (code) {
            StandardIntegrityErrorCode.API_NOT_AVAILABLE,
            StandardIntegrityErrorCode.PLAY_STORE_NOT_FOUND,
            StandardIntegrityErrorCode.PLAY_SERVICES_NOT_FOUND -> "UNSUPPORTED"
            StandardIntegrityErrorCode.NETWORK_ERROR,
            StandardIntegrityErrorCode.TOO_MANY_REQUESTS,
            StandardIntegrityErrorCode.GOOGLE_SERVER_UNAVAILABLE,
            StandardIntegrityErrorCode.CLIENT_TRANSIENT_ERROR,
            StandardIntegrityErrorCode.INTERNAL_ERROR -> "TRANSIENT"
            else -> "FAILED"
        }
        result.error(kind, e.message ?: "Play Integrity request failed", code)
    }
}
