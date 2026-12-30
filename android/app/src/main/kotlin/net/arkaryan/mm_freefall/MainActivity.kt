package net.arkaryan.mm_freefall

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts two small method channels:
 *  - "mm_freefall/accessibility": click / swipe / scroll / global actions
 *    through [MmAccessibilityService] (only when the user enabled it).
 *  - "mm_freefall/voice": push-to-talk contract. Recognition is not wired
 *    yet in v0.1.0, so it honestly reports NOT_WIRED and the Dart side
 *    falls back to typing. No transcription is faked.
 */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "mm_freefall/accessibility")
            .setMethodCallHandler { call, result ->
                val service = MmAccessibilityService.instance
                when (call.method) {
                    "isEnabled" -> result.success(service != null)
                    "click" -> {
                        val x = (call.argument<Number>("x"))?.toFloat()
                        val y = (call.argument<Number>("y"))?.toFloat()
                        if (service == null) {
                            result.error("NOT_ENABLED", NOT_ENABLED_MESSAGE, null)
                        } else if (x == null || y == null) {
                            result.error("BAD_ARGS", "click needs x and y.", null)
                        } else {
                            result.success(service.tap(x, y))
                        }
                    }
                    "swipe" -> {
                        val x1 = (call.argument<Number>("x1"))?.toFloat() ?: 0f
                        val y1 = (call.argument<Number>("y1"))?.toFloat() ?: 0f
                        val x2 = (call.argument<Number>("x2"))?.toFloat() ?: x1
                        val y2 = (call.argument<Number>("y2"))?.toFloat() ?: y1
                        if (service == null) {
                            result.error("NOT_ENABLED", NOT_ENABLED_MESSAGE, null)
                        } else {
                            result.success(service.swipe(x1, y1, x2, y2, 300L))
                        }
                    }
                    "scroll" -> {
                        val down = call.argument<Boolean>("down") ?: true
                        val amount = (call.argument<Number>("amount"))?.toFloat() ?: 1f
                        if (service == null) {
                            result.error("NOT_ENABLED", NOT_ENABLED_MESSAGE, null)
                        } else {
                            result.success(service.scroll(down, amount))
                        }
                    }
                    "globalAction" -> {
                        val action = call.argument<String>("action") ?: ""
                        if (service == null) {
                            result.error("NOT_ENABLED", NOT_ENABLED_MESSAGE, null)
                        } else {
                            result.success(service.global(action))
                        }
                    }
                    "openApp" -> {
                        val app = call.argument<String>("app")?.trim().orEmpty()
                        result.success(openAppByPackage(app))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, "mm_freefall/voice")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(false)
                    "startListening" -> result.error(
                        "NOT_WIRED",
                        "Voice input is not wired on this platform yet — type instead.",
                        null,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    /** Opens an app by exact package name, e.g. "com.android.chrome". */
    private fun openAppByPackage(packageName: String): Boolean {
        if (packageName.isEmpty()) return false
        val intent: Intent =
            packageManager.getLaunchIntentForPackage(packageName) ?: return false
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    companion object {
        private const val NOT_ENABLED_MESSAGE =
            "Mm Freefall accessibility service is not enabled. " +
                "Open Settings > Accessibility > Installed apps > Mm Freefall and turn it on."
    }
}
