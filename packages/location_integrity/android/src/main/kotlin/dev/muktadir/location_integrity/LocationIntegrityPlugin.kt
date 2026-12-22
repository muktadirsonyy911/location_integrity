package dev.muktadir.location_integrity

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Flutter entry point: device checks and Play Integrity attestation. */
class LocationIntegrityPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val playIntegrity by lazy { PlayIntegrity(context) }
    private val mainHandler = Handler(Looper.getMainLooper())
    private var executor: ExecutorService? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        executor = Executors.newSingleThreadExecutor()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkDevice" -> {
                val packages = call.argument<List<String>>("spoofingPackages") ?: emptyList()
                // File, /proc and package-manager reads stay off the UI thread;
                // the result is delivered back on the main thread.
                val worker = executor
                if (worker == null) {
                    result.error("CHECK_FAILED", "Plugin is detached", null)
                    return
                }
                worker.execute {
                    try {
                        val checks = DeviceChecks(context).run(packages)
                        mainHandler.post { result.success(checks) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("CHECK_FAILED", e.message, null) }
                    }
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
        executor?.shutdown()
        executor = null
    }

    companion object {
        const val CHANNEL = "dev.muktadir/location_integrity"
    }
}
