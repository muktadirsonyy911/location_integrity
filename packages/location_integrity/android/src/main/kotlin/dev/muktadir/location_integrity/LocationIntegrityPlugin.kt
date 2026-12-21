package dev.muktadir.location_integrity

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Flutter entry point: device checks and Play Integrity attestation. */
class LocationIntegrityPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val playIntegrity by lazy { PlayIntegrity(context) }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkDevice" -> {
                val packages = call.argument<List<String>>("spoofingPackages") ?: emptyList()
                try {
                    result.success(DeviceChecks(context).run(packages))
                } catch (e: Exception) {
                    result.error("CHECK_FAILED", e.message, null)
                }
            }
            "preparePlayIntegrity" -> {
                val project = call.argument<Number>("cloudProjectNumber")
                if (project == null) {
                    result.error("FAILED", "cloudProjectNumber is required", null)
                } else {
                    playIntegrity.prepare(project.toLong(), result)
                }
            }
            "requestPlayIntegrityToken" -> {
                val hash = call.argument<String>("requestHash")
                if (hash == null) {
                    result.error("FAILED", "requestHash is required", null)
                } else {
                    playIntegrity.requestToken(hash, result)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    companion object {
        const val CHANNEL = "dev.muktadir/location_integrity"
    }
}
