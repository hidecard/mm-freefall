package net.arkaryan.mm_freefall

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.Locale

/**
 * Hosts small platform channels:
 *  - "mm_freefall/accessibility": click / clickTarget / typeText / swipe /
 *    scroll / global actions through [MmAccessibilityService] (only when
 *    the user enabled it). Named-target click reads visible labels
 *    on-device only; typing into a password field is refused.
 *    Onboarding (v1.0.0): serviceEnabledInSettings reads
 *    Settings.Secure (ACCESSIBILITY_ENABLED +
 *    ENABLED_ACCESSIBILITY_SERVICES) so Dart can show live on/off
 *    status, and openAccessibilitySettings opens the system
 *    Accessibility settings screen. Neither can enable the service;
 *    only the user can flip that switch.
 *  - "mm_freefall/tts": speak/stop the final result summary with the
 *    system [TextToSpeech] engine (v0.5.0, off by default in Dart).
 *  - "mm_freefall/voice" + "mm_freefall/voice_events": push-to-talk with
 *    the system [SpeechRecognizer] (v0.2.0). Partial/final transcripts and
 *    plain errors are streamed to Dart; nothing is faked when no
 *    recognizer is available. Depending on the device, Android's speech
 *    service may process the audio off-device — the Dart UI says so.
 *    v1.0.1: only the standard recognizer extras are sent (the old
 *    EXTRA_CALLING_PACKAGE / EXTRA_LANGUAGE_PREFERENCE /
 *    EXTRA_ONLY_RETURN_LANGUAGE_PREFERENCE set is rejected with
 *    ERROR_CLIENT (5) by some Xiaomi/Google speech services, EN and
 *    MM alike). If ERROR_CLIENT / ERROR_RECOGNIZER_BUSY still comes
 *    back after one fresh-recognizer retry — or no recognition
 *    service exists at all — the system voice dialog
 *    (ACTION_RECOGNIZE_SPEECH activity) opens instead and its
 *    transcript returns on the same event channel, so voice works
 *    even when the in-process service path is broken. The "voice"
 *    channel also answers "diagnostics" (recognizer available +
 *    component, dialog component, microphone permission state) for
 *    the copyable bug-report diagnostics.
 *  - "mm_freefall/screen": screen capture. One-shot by default
 *    (v0.2.0): system MediaProjection consent, exactly one frame,
 *    teardown. With the opt-in "Continuous screen in Live" (v0.6.0,
 *    default OFF in Dart) one consented projection session is kept
 *    for the live session and frames are grabbed on Dart's request
 *    only (interval/private/background/session rules live in Dart);
 *    captureSessionStop, projection stop, or destroy tears it down.
 *  - "mm_freefall/companion" (v1.1.0, floating window v1.2.0):
 *    moveTaskToBack for the opt-in, consented auto-minimize in
 *    Background mode (Dart decides when; never when a
 *    confirmation dialog is pending); overlay ("draw over other
 *    apps") permission status/settings; the floating companion
 *    window itself (small parachute + status + Stop,
 *    TYPE_APPLICATION_OVERLAY via WindowManager, shown only
 *    when Dart's default-OFF toggle is on AND
 *    Settings.canDrawOverlays is granted — re-checked here and
 *    polled while shown, so revoking the permission removes
 *    it); and routine-reminder sync (AlarmManager +
 *    notification, see RoutineReminders). The floating window
 *    reads no screen content and cannot tap anything; tap opens
 *    this app, Stop calls back to Dart to stop the run. Drag
 *    position persists (v1.3.0): where the user leaves the
 *    window is saved in SharedPreferences and restored —
 *    clamped to the current display, so rotation or a smaller
 *    screen can never strand it off-screen — next time it shows.
 */
class MainActivity : FlutterActivity() {

    // Voice state. One SpeechRecognizer per listening session,
    // destroyed and recreated every time (v0.9.1): reusing one, or
    // startListening immediately after destroy(), is the classic
    // Android ERROR_CLIENT (5) cause. A generation counter makes
    // callbacks from a destroyed recognizer no-ops.
    private var voiceEvents: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingVoiceLocale: String = "en-US"
    private var pendingStartResult: MethodChannel.Result? = null
    private var voiceGeneration: Int = 0
    private var voiceRetriedClientError: Boolean = false
    // System voice-dialog fallback (v1.0.1): at most one dialog per
    // Talk press, and its result is ignored if the user cancelled
    // (generation moved on) while it was open.
    private var voiceDialogActive: Boolean = false
    private var voiceDialogGeneration: Int = 0
    private var voiceFallbackAttempted: Boolean = false
    private var voiceStopping: Boolean = false
    private var voiceHeardPartial: Boolean = false
    private var voiceRetryRunnable: Runnable? = null
    private var voiceStopFallbackRunnable: Runnable? = null

    // Screen-capture state (one capture at a time; plus the opt-in
    // continuous session, v0.6.0).
    private var pendingScreenResult: MethodChannel.Result? = null
    private var pendingScreenSessionStart: Boolean = false
    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var sessionActive: Boolean = false
    private var sessionWidth: Int = 0
    private var sessionHeight: Int = 0
    private var latestSessionPng: ByteArray? = null
    private var pendingSessionFrameResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // Text-to-speech state (engine init is asynchronous; one pending
    // utterance is kept while it starts).
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingTtsResult: MethodChannel.Result? = null
    private var pendingTtsText: String = ""
    private var pendingTtsLocale: String = "en-US"

    // Floating companion overlay (v1.2.0): one WindowManager
    // view owned by this activity (application context, so it
    // survives auto-minimize), removed on Stop, toggle-off,
    // permission loss, or destroy.
    private var companionChannel: MethodChannel? = null
    private var overlayView: View? = null
    private var overlayStatusText: TextView? = null
    private var overlayStopButton: Button? = null
    private var overlayParams: WindowManager.LayoutParams? = null
    private val overlayPermissionPoll = object : Runnable {
        override fun run() {
            if (overlayView == null) return
            if (!Settings.canDrawOverlays(this@MainActivity)) {
                hideFloatingOverlay()
                companionChannel?.invokeMethod("overlayPermissionLost", null)
                return
            }
            mainHandler.postDelayed(this, OVERLAY_POLL_MS)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "mm_freefall/accessibility")
            .setMethodCallHandler { call, result ->
                val service = MmAccessibilityService.instance
                when (call.method) {
                    "isEnabled" -> result.success(service != null)
                    "serviceEnabledInSettings" -> {
                        // Settings.Secure is the system's own record
                        // of which accessibility services the user
                        // enabled. Raw values go to Dart, which
                        // parses the colon-separated component list
                        // (unit-tested there); serviceBound says
                        // whether Android has actually started it.
                        val accessibilityEnabled = try {
                            Settings.Secure.getInt(
                                contentResolver,
                                Settings.Secure.ACCESSIBILITY_ENABLED,
                                0
                            ) == 1
                        } catch (e: Exception) {
                            false
                        }
                        val enabledServices = try {
                            Settings.Secure.getString(
                                contentResolver,
                                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                            )
                        } catch (e: Exception) {
                            null
                        }
                        result.success(
                            mapOf(
                                "accessibilityEnabled" to accessibilityEnabled,
                                "enabledServices" to enabledServices,
                                "component" to
                                    "$packageName/.MmAccessibilityService",
                                "serviceBound" to (service != null)
                            )
                        )
                    }
                    "openAccessibilitySettings" -> {
                        // Opens system Accessibility settings only;
                        // enabling stays the user's own tap there.
                        val opened = try {
                            startActivity(
                                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            true
                        } catch (e: Exception) {
                            false
                        }
                        result.success(opened)
                    }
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
                    "clickTarget" -> {
                        val target = call.argument<String>("target")?.trim().orEmpty()
                        if (service == null) {
                            result.error("NOT_ENABLED", NOT_ENABLED_MESSAGE, null)
                        } else if (target.isEmpty()) {
                            result.success("not_found")
                        } else {
                            result.success(service.clickTarget(target))
                        }
                    }
                    "typeText" -> {
                        val text = call.argument<String>("text").orEmpty()
                        if (service == null) {
                            result.error("NOT_ENABLED", NOT_ENABLED_MESSAGE, null)
                        } else if (text.isEmpty()) {
                            result.success("set_text_refused")
                        } else {
                            result.success(service.typeText(text))
                        }
                    }
                    "openApp" -> {
                        val app = call.argument<String>("app")?.trim().orEmpty()
                        result.success(openAppByPackage(app))
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(messenger, "mm_freefall/voice_events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    voiceEvents = events
                }

                override fun onCancel(arguments: Any?) {
                    voiceEvents = null
                }
            })

        MethodChannel(messenger, "mm_freefall/voice")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(
                        SpeechRecognizer.isRecognitionAvailable(this),
                    )
                    "diagnostics" -> result.success(voiceDiagnostics())
                    "start" -> {
                        val locale = call.argument<String>("locale") ?: "en-US"
                        startVoice(locale, result)
                    }
                    "stop" -> {
                        stopVoice()
                        result.success(null)
                    }
                    "cancel" -> {
                        cancelVoice()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, "mm_freefall/screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capture" -> startScreenCapture(result)
                    "captureSessionStart" -> startScreenSession(result)
                    "captureSessionFrame" -> grabSessionFrame(result)
                    "captureSessionStop" -> stopScreenSession(result)
                    else -> result.notImplemented()
                }
            }

        companionChannel = MethodChannel(messenger, "mm_freefall/companion")
        companionChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "moveTaskToBack" -> {
                        // Sends this task to the background so a
                        // consented Background run does not cover
                        // the app it acts in. False = Android
                        // refused; Dart logs that plainly.
                        val moved = try {
                            moveTaskToBack(true)
                        } catch (e: Exception) {
                            false
                        }
                        result.success(moved)
                    }
                    "overlayStatus" -> {
                        val canDraw = try {
                            Settings.canDrawOverlays(this)
                        } catch (e: Exception) {
                            false
                        }
                        result.success(
                            mapOf(
                                "canDrawOverlays" to canDraw,
                                "overlayShowing" to (overlayView != null),
                            )
                        )
                    }
                    "openOverlaySettings" -> {
                        // Opens the system "Draw over other apps"
                        // screen for this app only; granting stays
                        // the user's own tap there.
                        val opened = try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:$packageName"),
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            true
                        } catch (e: Exception) {
                            try {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION
                                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                                true
                            } catch (e2: Exception) {
                                false
                            }
                        }
                        result.success(opened)
                    }
                    "showOverlay" -> {
                        // Dart only asks when its default-OFF
                        // toggle is on; the grant is re-checked
                        // natively before anything is drawn.
                        val status = call.argument<String>("status")
                            ?.take(80) ?: "Ready"
                        val stopLabel = call.argument<String>("stopLabel")
                            ?.take(24) ?: "Stop"
                        result.success(showFloatingOverlay(status, stopLabel))
                    }
                    "hideOverlay" -> {
                        hideFloatingOverlay()
                        result.success(true)
                    }
                    "syncRoutineReminders" -> {
                        val raw = call.argument<List<*>>("reminders")
                            ?: emptyList<Any>()
                        val reminders = raw.mapNotNull { entry ->
                            val map = entry as? Map<*, *>
                                ?: return@mapNotNull null
                            val minutes = (map["minutes"] as? Number)
                                ?.toInt() ?: return@mapNotNull null
                            if (minutes !in 0..1439) {
                                return@mapNotNull null
                            }
                            RoutineReminder(
                                name = map["name"]?.toString() ?: "",
                                minutes = minutes,
                                title = map["title"]?.toString() ?: "",
                                body = map["body"]?.toString() ?: "",
                            )
                        }
                        RoutineReminders.sync(this, reminders)
                        result.success(true)
                    }
                    "requestNotificationPermission" -> {
                        result.success(requestNotificationPermission())
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, "mm_freefall/tts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> {
                        val text = call.argument<String>("text")?.trim().orEmpty()
                        val locale = call.argument<String>("locale") ?: "en-US"
                        speakResult(text, locale, result)
                    }
                    "stop" -> {
                        stopSpeaking()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }


    // ------------------------------------------------- floating companion

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()

    // Floating-companion drag position (v1.3.0): persisted in
    // SharedPreferences (x = distance from the end edge, y =
    // distance from the top, matching Gravity.TOP|END), restored
    // on show and clamped into the display on restore, on every
    // drag move, and once the real view size is known.
    private fun overlayPrefs() =
        getSharedPreferences("mm_freefall_companion", Context.MODE_PRIVATE)

    private fun clampOverlayPosition(
        params: WindowManager.LayoutParams,
        viewWidth: Int,
        viewHeight: Int,
    ) {
        val metrics = resources.displayMetrics
        val maxX = maxOf(0, metrics.widthPixels - maxOf(viewWidth, dp(48)))
        val maxY = maxOf(0, metrics.heightPixels - maxOf(viewHeight, dp(48)))
        params.x = params.x.coerceIn(0, maxX)
        params.y = params.y.coerceIn(0, maxY)
    }

    private fun saveOverlayPosition(params: WindowManager.LayoutParams) {
        try {
            overlayPrefs().edit()
                .putInt("overlay_x", params.x)
                .putInt("overlay_y", params.y)
                .apply()
        } catch (e: Exception) {
            // Position memory is a nicety; never fail the drag.
        }
    }

    /**
     * Shows/updates the small floating companion window
     * (v1.2.0): parachute + status + Stop, draggable, tap opens
     * the app. Returns false and draws nothing when the overlay
     * permission is not granted, whatever Dart believed.
     */
    private fun showFloatingOverlay(status: String, stopLabel: String): Boolean {
        if (!Settings.canDrawOverlays(this)) {
            hideFloatingOverlay()
            return false
        }
        overlayStatusText?.text = status
        overlayStopButton?.text = stopLabel
        if (overlayView != null) return true

        val parachute = TextView(this).apply {
            text = "\uD83E\uDE82" // parachute
            textSize = 20f
            contentDescription = "Mm Freefall floating companion"
        }
        val statusText = TextView(this).apply {
            text = status
            textSize = 13f
            setTextColor(Color.WHITE)
            maxWidth = dp(170)
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        val stopButton = Button(this).apply {
            text = stopLabel
            textSize = 12f
            minWidth = 0
            minimumWidth = 0
            minHeight = dp(40)
            minimumHeight = dp(40)
            setPadding(dp(10), 0, dp(10), 0)
            setOnClickListener {
                hideFloatingOverlay()
                companionChannel?.invokeMethod("overlayStopRequested", null)
            }
        }
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), dp(6), dp(6), dp(6))
            background = GradientDrawable().apply {
                cornerRadius = dp(24).toFloat()
                setColor(Color.argb(235, 10, 60, 52))
            }
            addView(parachute)
            addView(
                statusText,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { setMargins(dp(6), 0, dp(8), 0) },
            )
            addView(stopButton)
        }

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            },
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            // Restore the remembered drag position (v1.3.0),
            // defaulting to the top-end corner; clamped with an
            // estimated size now and the real size after layout.
            val prefs = overlayPrefs()
            x = prefs.getInt("overlay_x", dp(12))
            y = prefs.getInt("overlay_y", dp(72))
            clampOverlayPosition(this, dp(280), dp(56))
        }

        // Drag to move; a tap (barely moved) opens the app. The
        // Stop button keeps its own click.
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0
        var startY = 0
        container.setOnTouchListener { view, event ->
            val windowManager =
                getSystemService(Context.WINDOW_SERVICE) as WindowManager
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = params.x
                    startY = params.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    // Gravity is TOP|END: moving right shrinks x.
                    // Clamped so the window can never be dragged
                    // (and lost) off-screen.
                    params.x = startX - (event.rawX - downRawX).toInt()
                    params.y = startY + (event.rawY - downRawY).toInt()
                    clampOverlayPosition(params, view.width, view.height)
                    try {
                        windowManager.updateViewLayout(view, params)
                    } catch (e: Exception) {
                        // View already removed; nothing to move.
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    val moved = abs(event.rawX - downRawX) +
                        abs(event.rawY - downRawY)
                    if (moved < dp(10)) {
                        view.performClick()
                        openAppFromOverlay()
                    } else {
                        // Remember where it was left (v1.3.0).
                        clampOverlayPosition(params, view.width, view.height)
                        saveOverlayPosition(params)
                    }
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    clampOverlayPosition(params, view.width, view.height)
                    saveOverlayPosition(params)
                    true
                }
                else -> false
            }
        }

        return try {
            val windowManager =
                getSystemService(Context.WINDOW_SERVICE) as WindowManager
            windowManager.addView(container, params)
            // Re-clamp with the real measured size (rotation or a
            // remembered position from a larger display).
            container.post {
                if (overlayView === container) {
                    clampOverlayPosition(params, container.width, container.height)
                    try {
                        windowManager.updateViewLayout(container, params)
                    } catch (e: Exception) {
                        // View already removed; nothing to move.
                    }
                }
            }
            overlayView = container
            overlayStatusText = statusText
            overlayStopButton = stopButton
            overlayParams = params
            mainHandler.removeCallbacks(overlayPermissionPoll)
            mainHandler.postDelayed(overlayPermissionPoll, OVERLAY_POLL_MS)
            true
        } catch (e: Exception) {
            // Permission revoked between check and add, or the
            // window was refused: draw nothing, report plainly.
            overlayView = null
            overlayStatusText = null
            overlayStopButton = null
            overlayParams = null
            false
        }
    }

    private fun hideFloatingOverlay() {
        mainHandler.removeCallbacks(overlayPermissionPoll)
        val view = overlayView ?: return
        overlayView = null
        overlayStatusText = null
        overlayStopButton = null
        overlayParams = null
        try {
            val windowManager =
                getSystemService(Context.WINDOW_SERVICE) as WindowManager
            windowManager.removeView(view)
        } catch (e: Exception) {
            // Already removed by the system (permission revoked).
        }
    }

    private fun openAppFromOverlay() {
        try {
            startActivity(
                Intent(this, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                )
            )
        } catch (e: Exception) {
            // Nothing sensible to do; the window stays.
        }
    }

    /** Android 13+ notification permission for routine
     * reminders; asked only when the user sets a reminder. */
    private fun requestNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < 33) return true
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            return true
        }
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_POST_NOTIFICATIONS,
        )
        // The system dialog decides; the due banner works either
        // way, so this is not a failure to report.
        return true
    }

    // ------------------------------------------------------------ tts

    /**
     * Speaks one short result summary. The engine starts lazily on
     * first use; while it initializes, the latest request is kept and
     * spoken (or plainly failed) when init finishes. A missing voice
     * for the locale is an honest error, never silent pretend-speech.
     */
    private fun speakResult(text: String, locale: String, result: MethodChannel.Result) {
        if (text.isEmpty()) {
            result.error("BAD_ARGS", "Nothing to speak.", null)
            return
        }
        if (ttsReady) {
            speakNow(text, locale, result)
            return
        }
        // Replace any older pending utterance; it was never spoken.
        pendingTtsResult?.success(false)
        pendingTtsResult = result
        pendingTtsText = text
        pendingTtsLocale = locale
        if (tts == null) {
            tts = TextToSpeech(this) { status ->
                mainHandler.post {
                    val pending = pendingTtsResult
                    pendingTtsResult = null
                    if (status == TextToSpeech.SUCCESS) {
                        ttsReady = true
                        if (pending != null) {
                            speakNow(pendingTtsText, pendingTtsLocale, pending)
                        }
                    } else {
                        tts = null
                        ttsReady = false
                        pending?.error(
                            "UNAVAILABLE",
                            "The system speech engine could not start, so " +
                                "the result was not spoken. It is in the log.",
                            null,
                        )
                    }
                }
            }
        }
    }

    private fun speakNow(text: String, locale: String, result: MethodChannel.Result) {
        val engine = tts
        if (engine == null || !ttsReady) {
            result.error(
                "UNAVAILABLE",
                "The system speech engine is not ready, so the result " +
                    "was not spoken. It is in the log.",
                null,
            )
            return
        }
        val language = engine.setLanguage(Locale.forLanguageTag(locale))
        if (language == TextToSpeech.LANG_MISSING_DATA ||
            language == TextToSpeech.LANG_NOT_SUPPORTED
        ) {
            result.error(
                "LANGUAGE_UNAVAILABLE",
                "No speech voice for $locale is installed on this " +
                    "device, so the result was not spoken. It is in the log.",
                null,
            )
            return
        }
        val queued = engine.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "mm-freefall-result",
        )
        if (queued == TextToSpeech.SUCCESS) {
            result.success(true)
        } else {
            result.error(
                "UNAVAILABLE",
                "The system speech engine refused the summary, so " +
                    "nothing was spoken. It is in the log.",
                null,
            )
        }
    }

    private fun stopSpeaking() {
        // A pending (not yet spoken) summary is cancelled plainly.
        pendingTtsResult?.success(false)
        pendingTtsResult = null
        try {
            tts?.stop()
        } catch (e: Exception) {
            // Best effort.
        }
    }

    // ---------------------------------------------------------------- voice

    private fun startVoice(locale: String, result: MethodChannel.Result) {
        if (voiceDialogActive) {
            result.error(
                "RECOGNIZER_BUSY",
                "The system voice dialog is already open. Speak " +
                    "there, or close it, then hold Talk again. " +
                    "Or type instead.",
                null,
            )
            return
        }
        if (pendingStartResult != null) {
            result.error(
                "RECOGNIZER_BUSY",
                "Voice input is already starting. Wait a moment, " +
                    "then hold Talk again. Or type instead.",
                null,
            )
            return
        }
        if (pendingVoiceResult != null) {
            // A microphone-permission request is already on screen;
            // never overwrite its result (the first caller would hang).
            result.error(
                "BUSY",
                "Microphone permission is already being asked. " +
                    "Answer that first, then hold Talk again. Or type instead.",
                null,
            )
            return
        }
        pendingVoiceLocale = locale
        // Availability first, then microphone permission, then start:
        // starting without either is an ERROR_CLIENT (5) on many phones.
        // No recognition *service* does not end voice (v1.0.1): the
        // system voice dialog is a separate activity and may still
        // exist (it also needs no RECORD_AUDIO grant from this app —
        // it runs in the voice app's own process).
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            val generation = ++voiceGeneration
            voiceFallbackAttempted = false
            voiceStopping = false
            voiceHeardPartial = false
            if (!launchVoiceDialog(locale, generation, result)) {
                result.error(
                    "VOICE_DIALOG_UNAVAILABLE",
                    voiceDialogUnavailableMessage(locale),
                    null,
                )
            }
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            // Ask first; onRequestPermissionsResult starts or reports back.
            pendingVoiceResult = result
            pendingVoiceLocale = locale
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.RECORD_AUDIO),
                REQUEST_RECORD_AUDIO,
            )
            return
        }
        beginRecognition(locale, result)
    }

    private fun beginRecognition(locale: String, result: MethodChannel.Result) {
        val generation = ++voiceGeneration
        voiceRetriedClientError = false
        voiceFallbackAttempted = false
        voiceStopping = false
        voiceHeardPartial = false
        pendingStartResult = result
        cancelVoiceRunnables()
        if (recognizer != null) {
            // Destroy the old recognizer and let the speech service
            // settle before creating the next one; an immediate
            // startListening after destroy() races into ERROR_CLIENT.
            destroyRecognizer(cancelFirst = true)
            val retry = Runnable {
                if (generation == voiceGeneration) {
                    createAndStartRecognition(locale, result, generation)
                }
            }
            voiceRetryRunnable = retry
            mainHandler.postDelayed(retry, RECOGNIZER_SETTLE_MS)
        } else {
            createAndStartRecognition(locale, result, generation)
        }
    }

    private fun createAndStartRecognition(
        locale: String,
        result: MethodChannel.Result?,
        generation: Int,
    ) {
        if (generation != voiceGeneration) return // cancelled meanwhile
        if (pendingStartResult === result) pendingStartResult = null
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            // Service vanished between check and start: the system
            // voice dialog may still work (v1.0.1).
            if (!launchVoiceDialog(locale, generation, result)) {
                failVoiceStart(
                    result,
                    "VOICE_DIALOG_UNAVAILABLE",
                    voiceDialogUnavailableMessage(locale),
                )
            }
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            failVoiceStart(
                result,
                "PERMISSION_DENIED",
                "Microphone permission is off for Mm Freefall, so " +
                    "voice input cannot run. Allow it in Settings > " +
                    "Apps > Mm Freefall > Permissions, or type instead.",
            )
            return
        }
        val speech = try {
            SpeechRecognizer.createSpeechRecognizer(this)
        } catch (e: Exception) {
            // A broken speech service can throw here instead of
            // reporting ERROR_CLIENT; same fallback (v1.0.1).
            if (!launchVoiceDialog(locale, generation, result)) {
                failVoiceStart(
                    result,
                    "VOICE_DIALOG_UNAVAILABLE",
                    voiceDialogUnavailableMessage(locale),
                )
            }
            return
        }
        recognizer = speech
        speech.setRecognitionListener(object : RecognitionListener {
            private fun stale(): Boolean =
                generation != voiceGeneration || recognizer !== speech

            override fun onReadyForSpeech(params: Bundle?) {
                if (stale()) return
                // A retry after a partial must not wipe heard text.
                if (!(voiceRetriedClientError && voiceHeardPartial)) {
                    sendVoiceEvent("started")
                }
            }

            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}

            override fun onError(error: Int) {
                if (stale()) return
                val fallbackError =
                    error == SpeechRecognizer.ERROR_CLIENT ||
                        error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY
                if (fallbackError &&
                    !voiceRetriedClientError &&
                    !voiceStopping
                ) {
                    // Retry once with a fresh recognizer after a
                    // settle delay before telling the user anything.
                    voiceRetriedClientError = true
                    destroyRecognizer(cancelFirst = true)
                    val retry = Runnable {
                        if (generation == voiceGeneration) {
                            createAndStartRecognition(locale, null, generation)
                        }
                    }
                    voiceRetryRunnable = retry
                    mainHandler.postDelayed(retry, RECOGNIZER_RETRY_MS)
                    return
                }
                if (fallbackError && !voiceStopping) {
                    // Still error 5 / busy after the retry (v1.0.1):
                    // the in-process service path is broken on this
                    // phone, so open the system voice dialog instead
                    // of failing. Its transcript (or a plain cancel)
                    // arrives on the same event channel.
                    destroyRecognizer(cancelFirst = true)
                    if (launchVoiceDialog(locale, generation, null)) {
                        return
                    }
                    voiceStopping = false
                    sendVoiceEvent(
                        "error",
                        code = "VOICE_DIALOG_UNAVAILABLE",
                        message = voiceDialogUnavailableMessage(locale),
                    )
                    return
                }
                voiceStopping = false
                sendVoiceEvent(
                    "error",
                    code = voiceErrorCode(error),
                    message = voiceErrorMessage(error, locale),
                )
                destroyRecognizer()
            }

            override fun onResults(results: Bundle?) {
                if (stale()) return
                val text = results
                    ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull()
                    .orEmpty()
                voiceStopping = false
                sendVoiceEvent("final", text = text)
                destroyRecognizer()
            }

            override fun onPartialResults(partialResults: Bundle?) {
                if (stale()) return
                val text = partialResults
                    ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull()
                    .orEmpty()
                if (text.isNotEmpty()) {
                    voiceHeardPartial = true
                    sendVoiceEvent("partial", text = text)
                }
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        // Standard extras only (v1.0.1). The previous set also sent
        // EXTRA_LANGUAGE_PREFERENCE, EXTRA_ONLY_RETURN_LANGUAGE_
        // PREFERENCE (my-MM) and EXTRA_CALLING_PACKAGE; some
        // Xiaomi/Google speech services reject that combination
        // with ERROR_CLIENT (5) before listening — in English too,
        // which is how it showed on the phone. EXTRA_LANGUAGE alone
        // still asks for exactly the UI locale (my-MM / en-US); a
        // missing voice pack reports LANGUAGE_UNAVAILABLE and Dart
        // names the cause.
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        try {
            speech.startListening(intent)
            result?.success(null)
        } catch (e: Exception) {
            destroyRecognizer(cancelFirst = true)
            if (!voiceRetriedClientError && generation == voiceGeneration) {
                voiceRetriedClientError = true
                val retry = Runnable {
                    if (generation == voiceGeneration) {
                        createAndStartRecognition(locale, null, generation)
                    }
                }
                voiceRetryRunnable = retry
                mainHandler.postDelayed(retry, RECOGNIZER_RETRY_MS)
                // Listening starts on the retry; a final failure is
                // reported as an error event, not a hung start.
                result?.success(null)
            } else if (!launchVoiceDialog(locale, generation, result)) {
                failVoiceStart(
                    result,
                    "VOICE_DIALOG_UNAVAILABLE",
                    voiceDialogUnavailableMessage(locale),
                )
            }
        }
    }

    private fun failVoiceStart(
        result: MethodChannel.Result?,
        code: String,
        message: String,
    ) {
        if (result != null) {
            result.error(code, message, null)
        } else {
            sendVoiceEvent("error", code = code, message = message)
        }
    }

    /**
     * System voice-dialog fallback (v1.0.1): opens the
     * ACTION_RECOGNIZE_SPEECH activity (the phone's own voice UI,
     * e.g. Google's) with the same locale and standard extras.
     * This path does not use the in-process recognition service at
     * all, so it works when that service only returns
     * ERROR_CLIENT (5) / busy. Returns false — plainly, to the
     * caller — when no activity can handle it or launching throws;
     * the caller then reports VOICE_DIALOG_UNAVAILABLE. On success
     * the start [result] (when still pending) completes and a
     * "started" event with code SYSTEM_DIALOG tells Dart to show
     * "speak in the system voice dialog"; the transcript, a plain
     * cancel, or no-speech then arrives from [onActivityResult] on
     * the same event channel. At most one dialog per Talk press.
     */
    private fun launchVoiceDialog(
        locale: String,
        generation: Int,
        result: MethodChannel.Result?,
    ): Boolean {
        if (voiceDialogActive || voiceFallbackAttempted) return false
        if (generation != voiceGeneration) return false
        val burmese = locale.lowercase().startsWith("my")
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(
                RecognizerIntent.EXTRA_PROMPT,
                if (burmese) "ပြောပါ" else "Speak now",
            )
        }
        // No handler = no system voice dialog on this phone. The
        // manifest <queries> entry makes this resolve visible on
        // Android 11+.
        val handler = try {
            packageManager.resolveActivity(
                intent,
                PackageManager.MATCH_DEFAULT_ONLY,
            )
        } catch (e: Exception) {
            null
        }
        if (handler == null) return false
        voiceFallbackAttempted = true
        voiceDialogActive = true
        voiceDialogGeneration = generation
        voiceStopping = false
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQUEST_VOICE_DIALOG)
        } catch (e: ActivityNotFoundException) {
            voiceDialogActive = false
            return false
        } catch (e: Exception) {
            voiceDialogActive = false
            return false
        }
        sendVoiceEvent(
            "started",
            code = "SYSTEM_DIALOG",
            message = if (burmese) {
                "System voice dialog ပွင့်လာပါတယ် — အဲဒီမှာ ပြောပါ။"
            } else {
                "The system voice dialog opened — speak there."
            },
        )
        result?.success(null)
        return true
    }

    /** Plain cause when neither recognizer path can run. */
    private fun voiceDialogUnavailableMessage(locale: String): String {
        val burmese = locale.lowercase().startsWith("my")
        return "Voice input could not start on this device: the " +
            "speech recognizer failed (Android recognizer error 5) " +
            "and no system voice dialog app could open either. " +
            "Usual causes: microphone permission is off for Mm " +
            "Freefall, another app is using the microphone, " +
            (if (burmese) {
                "no Burmese voice is installed for the speech service"
            } else {
                "no voice is installed for that language"
            }) +
            ", or the phone's voice/speech service is disabled. " +
            "Check Settings > Apps > Mm Freefall > Permissions > " +
            "Microphone, enable the phone's voice app, then hold " +
            "Talk again — or type instead. Nothing was recorded."
    }

    /**
     * Voice diagnostics for the copyable bug report (v1.0.1):
     * whether a recognition service exists and which component
     * provides it, which activity would handle the system voice
     * dialog, and the microphone permission state. Read-only;
     * component names only, nothing about the user.
     */
    private fun voiceDiagnostics(): Map<String, Any?> {
        val serviceComponent = try {
            packageManager
                .queryIntentServices(
                    Intent(RecognitionService.SERVICE_INTERFACE),
                    0,
                )
                .firstOrNull()
                ?.serviceInfo
                ?.let { "${it.packageName}/${it.name}" }
        } catch (e: Exception) {
            null
        }
        val dialogComponent = try {
            packageManager
                .resolveActivity(
                    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH),
                    PackageManager.MATCH_DEFAULT_ONLY,
                )
                ?.activityInfo
                ?.let { "${it.packageName}/${it.name}" }
        } catch (e: Exception) {
            null
        }
        val micGranted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        return mapOf(
            "recognizerAvailable" to
                SpeechRecognizer.isRecognitionAvailable(this),
            "recognizerComponent" to serviceComponent,
            "dialogComponent" to dialogComponent,
            "micPermission" to if (micGranted) "granted" else "denied",
            "micPermissionRationale" to
                ActivityCompat.shouldShowRequestPermissionRationale(
                    this,
                    Manifest.permission.RECORD_AUDIO,
                ),
        )
    }

    /**
     * User tapped stop: ask the recognizer to finish and deliver its
     * final. Destroying immediately after stopListening() loses the
     * final and often surfaces ERROR_CLIENT, so destroy happens in
     * onResults/onError — or in the fallback below if neither comes.
     */
    private fun stopVoice() {
        if (voiceDialogActive) {
            // The system voice dialog has its own stop UI and
            // cannot be stopped from here; releasing Talk must not
            // discard the transcript it is about to return.
            return
        }
        val speech = recognizer
        if (speech == null) {
            // A start may still be settling/retrying: cancel it.
            if (voiceRetryRunnable != null || pendingStartResult != null) {
                cancelVoice()
            } else {
                sendVoiceEvent("stopped")
            }
            return
        }
        if (voiceStopping) return
        voiceStopping = true
        val generation = voiceGeneration
        try {
            speech.stopListening()
        } catch (e: Exception) {
            // Fallback below still releases the recognizer.
        }
        val fallback = Runnable {
            if (generation == voiceGeneration && recognizer === speech) {
                voiceStopping = false
                destroyRecognizer(cancelFirst = true)
                sendVoiceEvent("stopped")
            }
        }
        voiceStopFallbackRunnable = fallback
        mainHandler.postDelayed(fallback, STOP_FALLBACK_MS)
    }

    /**
     * Discard listening at once; no final is delivered. An open
     * system voice dialog cannot be closed from here, but the
     * generation bump makes its result a no-op when it returns.
     */
    private fun cancelVoice() {
        voiceGeneration++
        cancelVoiceRunnables()
        val pending = pendingStartResult
        pendingStartResult = null
        pending?.error(
            "CANCELLED",
            "Voice input was cancelled. Type instead.",
            null,
        )
        voiceStopping = false
        destroyRecognizer(cancelFirst = true)
        sendVoiceEvent("stopped")
    }

    private fun cancelVoiceRunnables() {
        voiceRetryRunnable?.let { mainHandler.removeCallbacks(it) }
        voiceRetryRunnable = null
        voiceStopFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
        voiceStopFallbackRunnable = null
    }

    private fun destroyRecognizer(cancelFirst: Boolean = false) {
        voiceStopFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
        voiceStopFallbackRunnable = null
        val speech = recognizer
        recognizer = null
        if (cancelFirst) {
            try {
                speech?.cancel()
            } catch (e: Exception) {
                // Already gone.
            }
        }
        try {
            speech?.destroy()
        } catch (e: Exception) {
            // Already gone.
        }
    }

    private fun sendVoiceEvent(
        type: String,
        text: String = "",
        code: String? = null,
        message: String? = null,
    ) {
        val event = HashMap<String, Any?>()
        event["type"] = type
        event["text"] = text
        if (code != null) event["code"] = code
        if (message != null) event["message"] = message
        mainHandler.post { voiceEvents?.success(event) }
    }

    private fun voiceErrorCode(error: Int): String = when (error) {
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "PERMISSION_DENIED"
        SpeechRecognizer.ERROR_NO_MATCH,
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "NO_SPEECH"
        SpeechRecognizer.ERROR_NETWORK,
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
        SpeechRecognizer.ERROR_SERVER,
        SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "NETWORK"
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "LANGUAGE_UNAVAILABLE"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "RECOGNIZER_BUSY"
        SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "TOO_MANY_REQUESTS"
        SpeechRecognizer.ERROR_AUDIO -> "AUDIO_ERROR"
        SpeechRecognizer.ERROR_CLIENT -> "CLIENT_ERROR"
        else -> "RECOGNIZER_ERROR"
    }

    /** Plain cause, never just a number (Dart localizes EN/MM too). */
    private fun voiceErrorMessage(error: Int, locale: String): String {
        val burmese = locale.lowercase().startsWith("my")
        return when (error) {
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                "Microphone permission is off for Mm Freefall, so " +
                    "voice input cannot run. Allow it in Settings > " +
                    "Apps > Mm Freefall > Permissions, or type instead."
            SpeechRecognizer.ERROR_NO_MATCH,
            SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
                "No speech was heard. Hold Talk and speak, or type instead."
            SpeechRecognizer.ERROR_NETWORK,
            SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
            SpeechRecognizer.ERROR_SERVER,
            SpeechRecognizer.ERROR_SERVER_DISCONNECTED ->
                "The speech service could not be reached. Check the " +
                    "connection, or type instead."
            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
            SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                if (burmese) {
                    "No Burmese voice is available on this device — " +
                        "the speech service has no my-MM voice pack. " +
                        "Download it in the speech service settings, " +
                        "switch the UI to English, or type instead."
                } else {
                    "That language is not available for voice input " +
                        "on this device — no voice pack for it is " +
                        "installed. Try the other UI language, or type instead."
                }
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY,
            SpeechRecognizer.ERROR_TOO_MANY_REQUESTS ->
                "The voice recognizer is busy — another app or an " +
                    "earlier listening is still using the microphone. " +
                    "Wait a moment, close other voice apps, then hold " +
                    "Talk again. Or type instead."
            SpeechRecognizer.ERROR_AUDIO ->
                "The microphone could not be read — it may be busy " +
                    "in another app, muted, or microphone permission " +
                    "is off for Mm Freefall. Or type instead."
            SpeechRecognizer.ERROR_CLIENT ->
                "Voice input could not start on this device " +
                    "(Android recognizer error 5). Usual causes: " +
                    "microphone permission is off for Mm Freefall, " +
                    "another app is using the microphone or voice " +
                    "recognizer, or " +
                    (if (burmese) {
                        "no Burmese voice is installed for the speech service"
                    } else {
                        "no voice is installed for that language"
                    }) +
                    ". Check the microphone permission, close other " +
                    "voice apps, then hold Talk again — or type instead."
            else ->
                "Voice input stopped with an error ($error). Usual " +
                    "causes: microphone permission, a busy recognizer, " +
                    "or no voice for that language on this device. " +
                    "Hold Talk to try again, or type instead."
        }
    }

    // --------------------------------------------------------- screen capture

    private fun startScreenCapture(result: MethodChannel.Result) {
        if (sessionActive) {
            // A consented continuous session is already running for
            // this live session; grab from it instead of showing
            // the system consent dialog again.
            grabSessionFrame(result)
            return
        }
        if (pendingScreenResult != null) {
            result.error(
                "BUSY",
                "A screen capture is already in progress. Nothing was attached or sent.",
                null,
            )
            return
        }
        val manager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (manager == null) {
            result.error(
                "UNAVAILABLE",
                "Screen capture is not available on this device. Nothing was attached or sent.",
                null,
            )
            return
        }
        pendingScreenResult = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(
                manager.createScreenCaptureIntent(),
                REQUEST_SCREEN_CAPTURE,
            )
        } catch (e: Exception) {
            pendingScreenResult = null
            result.error(
                "UNAVAILABLE",
                "The screen-capture consent dialog could not be opened. Nothing was attached or sent.",
                null,
            )
        }
    }

    @Deprecated("Activity result API kept simple for the consent intents")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_VOICE_DIALOG) {
            handleVoiceDialogResult(resultCode, data)
            return
        }
        if (requestCode != REQUEST_SCREEN_CAPTURE) return
        val result = pendingScreenResult ?: return
        pendingScreenResult = null
        val sessionStart = pendingScreenSessionStart
        pendingScreenSessionStart = false
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.error(
                "CONSENT_DENIED",
                "Screen capture was not allowed, so nothing was captured, attached or sent.",
                null,
            )
            return
        }
        if (sessionStart) {
            startSessionProjection(resultCode, data, result)
        } else {
            captureOneFrame(resultCode, data, result)
        }
    }

    /**
     * System voice-dialog outcome (v1.0.1), on the same event
     * channel as the recognizer: final transcript, plain cancel,
     * or plain no-speech. A result for a cancelled Talk press
     * (generation moved on) is dropped, never applied late.
     */
    private fun handleVoiceDialogResult(resultCode: Int, data: Intent?) {
        if (!voiceDialogActive) return
        voiceDialogActive = false
        if (voiceDialogGeneration != voiceGeneration) return
        voiceStopping = false
        if (resultCode == Activity.RESULT_OK) {
            val text = data
                ?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                ?.firstOrNull { it.isNotBlank() }
                ?.trim()
                .orEmpty()
            if (text.isNotEmpty()) {
                sendVoiceEvent("final", text = text)
            } else {
                sendVoiceEvent(
                    "error",
                    code = "NO_SPEECH",
                    message = "No speech was heard in the system " +
                        "voice dialog. Hold Talk and speak, or " +
                        "type instead.",
                )
            }
        } else {
            // RESULT_CANCELED or anything else: the user closed
            // the dialog (or it gave up). Plain, not an error 5.
            sendVoiceEvent(
                "error",
                code = "VOICE_DIALOG_CANCELLED",
                message = "The system voice dialog was closed " +
                    "before any speech was recognized, so nothing " +
                    "was recorded. Hold Talk to try again, or " +
                    "type instead.",
            )
        }
    }

    private fun captureOneFrame(
        resultCode: Int,
        data: Intent,
        result: MethodChannel.Result,
    ) {
        val manager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (manager == null) {
            result.error(
                "UNAVAILABLE",
                "Screen capture is not available on this device. Nothing was attached or sent.",
                null,
            )
            return
        }
        // Android 14: a mediaProjection foreground service must be running
        // before the virtual display is created.
        val serviceIntent = Intent(this, ScreenCaptureService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent)
        } else {
            startService(serviceIntent)
        }

        var finished = false
        fun finish(errorCode: String?, errorMessage: String?, frame: Map<String, Any?>?) {
            if (finished) return
            finished = true
            cleanupCapture()
            if (frame != null) {
                result.success(frame)
            } else {
                result.error(
                    errorCode ?: "CAPTURE_FAILED",
                    errorMessage
                        ?: "Screen capture failed. Nothing was attached or sent.",
                    null,
                )
            }
        }

        try {
            val projection = manager.getMediaProjection(resultCode, data)
            if (projection == null) {
                finish(
                    "CAPTURE_FAILED",
                    "Screen capture was refused by Android. Nothing was attached or sent.",
                    null,
                )
                return
            }
            mediaProjection = projection
            // Required on Android 14+ before createVirtualDisplay.
            projection.registerCallback(
                object : MediaProjection.Callback() {
                    override fun onStop() {
                        finish(
                            "CAPTURE_STOPPED",
                            "Screen capture was stopped. Nothing was attached or sent.",
                            null,
                        )
                    }
                },
                mainHandler,
            )

            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealMetrics(metrics)
            val width = metrics.widthPixels
            val height = metrics.heightPixels
            val density = metrics.densityDpi

            val reader = ImageReader.newInstance(
                width,
                height,
                PixelFormat.RGBA_8888,
                2,
            )
            imageReader = reader
            reader.setOnImageAvailableListener({ r ->
                val image: Image? = try {
                    r.acquireLatestImage()
                } catch (e: Exception) {
                    null
                }
                if (image == null) return@setOnImageAvailableListener
                try {
                    val png = imageToPng(image, width, height)
                    if (png == null) {
                        finish(
                            "CAPTURE_FAILED",
                            "The captured screen image could not be read. Nothing was attached or sent.",
                            null,
                        )
                    } else {
                        finish(
                            null,
                            null,
                            mapOf(
                                "bytes" to png,
                                "width" to width,
                                "height" to height,
                            ),
                        )
                    }
                } finally {
                    image.close()
                }
            }, mainHandler)

            virtualDisplay = projection.createVirtualDisplay(
                "MmFreefallCapture",
                width,
                height,
                density,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                reader.surface,
                null,
                mainHandler,
            )
            if (virtualDisplay == null) {
                finish(
                    "CAPTURE_FAILED",
                    "Android refused the capture display. Nothing was attached or sent.",
                    null,
                )
                return
            }
            // One frame only: give up plainly if none arrives.
            mainHandler.postDelayed(
                {
                    finish(
                        "CAPTURE_TIMEOUT",
                        "No screen image arrived in time. Nothing was attached or sent.",
                        null,
                    )
                },
                CAPTURE_TIMEOUT_MS,
            )
        } catch (e: Exception) {
            finish(
                "CAPTURE_FAILED",
                "Screen capture failed. Nothing was attached or sent.",
                null,
            )
        }
    }

    // ------------------------------------------------- continuous session
    //
    // v0.6.0 "Continuous screen in Live" (opt-in, default OFF in
    // Dart): one consented MediaProjection session is kept for the
    // live session so the system consent dialog is shown once, not
    // every capture interval. Dart decides when frames may be
    // captured (interval, private mode, backgrounded, session end)
    // and change-gates them; this side only grabs the latest frame
    // on request and tears everything down on captureSessionStop,
    // projection stop, or activity destroy. Nothing is captured
    // or sent by this side on its own.

    private fun startScreenSession(result: MethodChannel.Result) {
        if (sessionActive) {
            result.success(true)
            return
        }
        if (pendingScreenResult != null) {
            result.error(
                "BUSY",
                "A screen capture is already in progress. Nothing was captured or sent.",
                null,
            )
            return
        }
        val manager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (manager == null) {
            result.error(
                "UNAVAILABLE",
                "Screen capture is not available on this device. Nothing was captured or sent.",
                null,
            )
            return
        }
        pendingScreenResult = result
        pendingScreenSessionStart = true
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(
                manager.createScreenCaptureIntent(),
                REQUEST_SCREEN_CAPTURE,
            )
        } catch (e: Exception) {
            pendingScreenResult = null
            pendingScreenSessionStart = false
            result.error(
                "UNAVAILABLE",
                "The screen-capture consent dialog could not be opened. Nothing was captured or sent.",
                null,
            )
        }
    }

    private fun startSessionProjection(
        resultCode: Int,
        data: Intent,
        result: MethodChannel.Result,
    ) {
        val manager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (manager == null) {
            result.error(
                "UNAVAILABLE",
                "Screen capture is not available on this device. Nothing was captured or sent.",
                null,
            )
            return
        }
        // Android 14: mediaProjection foreground service first.
        val serviceIntent = Intent(this, ScreenCaptureService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent)
        } else {
            startService(serviceIntent)
        }
        try {
            val projection = manager.getMediaProjection(resultCode, data)
            if (projection == null) {
                cleanupCapture()
                result.error(
                    "CAPTURE_FAILED",
                    "Screen capture was refused by Android. Nothing was captured or sent.",
                    null,
                )
                return
            }
            mediaProjection = projection
            projection.registerCallback(
                object : MediaProjection.Callback() {
                    override fun onStop() {
                        // System/user stopped the projection: tear
                        // down; Dart's next frame request gets a
                        // plain NO_SESSION error and stops cleanly.
                        cleanupCapture()
                    }
                },
                mainHandler,
            )
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealMetrics(metrics)
            val width = metrics.widthPixels
            val height = metrics.heightPixels
            val density = metrics.densityDpi
            val reader = ImageReader.newInstance(
                width,
                height,
                PixelFormat.RGBA_8888,
                2,
            )
            imageReader = reader
            reader.setOnImageAvailableListener({ _ ->
                // Only consume an image when Dart is waiting for a
                // frame; otherwise leave the latest buffered so
                // acquireLatestImage returns the newest screen.
                val pending = pendingSessionFrameResult
                if (pending != null) {
                    pendingSessionFrameResult = null
                    grabSessionFrame(pending)
                }
            }, mainHandler)
            virtualDisplay = projection.createVirtualDisplay(
                "MmFreefallContinuousCapture",
                width,
                height,
                density,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                reader.surface,
                null,
                mainHandler,
            )
            if (virtualDisplay == null) {
                cleanupCapture()
                result.error(
                    "CAPTURE_FAILED",
                    "Android refused the capture display. Nothing was captured or sent.",
                    null,
                )
                return
            }
            sessionWidth = width
            sessionHeight = height
            latestSessionPng = null
            sessionActive = true
            result.success(true)
        } catch (e: Exception) {
            cleanupCapture()
            result.error(
                "CAPTURE_FAILED",
                "Continuous screen capture could not start. Nothing was captured or sent.",
                null,
            )
        }
    }

    private fun grabSessionFrame(result: MethodChannel.Result) {
        if (!sessionActive) {
            result.error(
                "NO_SESSION",
                "Continuous screen capture is not running. Nothing was captured or sent.",
                null,
            )
            return
        }
        // Rotation/resize: the virtual display still has the old
        // size, so frames (and coordinates from them) would be
        // wrong. Fail plainly; Dart stops continuous capture and
        // the user can restart the live session.
        val metrics = DisplayMetrics()
        @Suppress("DEPRECATION")
        windowManager.defaultDisplay.getRealMetrics(metrics)
        if (metrics.widthPixels != sessionWidth ||
            metrics.heightPixels != sessionHeight
        ) {
            result.error(
                "SESSION_RESIZED",
                "The display size changed (rotation?), so continuous screen capture stopped rather than return wrong-sized frames. Restart the live session to capture again.",
                null,
            )
            return
        }
        val reader = imageReader
        val image: Image? = try {
            reader?.acquireLatestImage()
        } catch (e: Exception) {
            null
        }
        if (image != null) {
            try {
                val png = imageToPng(image, sessionWidth, sessionHeight)
                if (png == null) {
                    result.error(
                        "CAPTURE_FAILED",
                        "The captured screen image could not be read. Nothing was attached or sent.",
                        null,
                    )
                } else {
                    latestSessionPng = png
                    result.success(sessionFrameMap(png))
                }
            } finally {
                image.close()
            }
            return
        }
        val cached = latestSessionPng
        if (cached != null) {
            // Screen has not produced a new image since the last
            // grab (static screen): the cached frame is current,
            // and Dart's change-gate will skip it as unchanged.
            result.success(sessionFrameMap(cached))
            return
        }
        // No frame yet (session just started): wait briefly for
        // the first image instead of failing the first tick.
        if (pendingSessionFrameResult != null) {
            result.error(
                "BUSY",
                "A screen capture is already in progress. Nothing was captured or sent.",
                null,
            )
            return
        }
        pendingSessionFrameResult = result
        mainHandler.postDelayed(
            {
                val pending = pendingSessionFrameResult
                if (pending === result) {
                    pendingSessionFrameResult = null
                    pending.error(
                        "CAPTURE_TIMEOUT",
                        "No screen image arrived in time. Nothing was captured or sent.",
                        null,
                    )
                }
            },
            CAPTURE_TIMEOUT_MS,
        )
    }

    private fun sessionFrameMap(png: ByteArray): Map<String, Any?> = mapOf(
        "bytes" to png,
        "width" to sessionWidth,
        "height" to sessionHeight,
        // Android frames are captured at real display size.
        "display_width" to sessionWidth,
        "display_height" to sessionHeight,
    )

    private fun stopScreenSession(result: MethodChannel.Result) {
        cleanupCapture()
        result.success(true)
    }

    private fun imageToPng(image: Image, width: Int, height: Int): ByteArray? {
        val plane = image.planes.firstOrNull() ?: return null
        val buffer = plane.buffer
        val pixelStride = plane.pixelStride
        val rowStride = plane.rowStride
        val rowPadding = rowStride - pixelStride * width
        val paddedWidth = width + rowPadding / pixelStride
        val bitmap = Bitmap.createBitmap(
            paddedWidth,
            height,
            Bitmap.Config.ARGB_8888,
        )
        bitmap.copyPixelsFromBuffer(buffer)
        val cropped = if (paddedWidth == width) {
            bitmap
        } else {
            Bitmap.createBitmap(bitmap, 0, 0, width, height)
        }
        val out = ByteArrayOutputStream()
        val ok = cropped.compress(Bitmap.CompressFormat.PNG, 100, out)
        if (cropped !== bitmap) cropped.recycle()
        bitmap.recycle()
        return if (ok) out.toByteArray() else null
    }

    private fun cleanupCapture() {
        sessionActive = false
        sessionWidth = 0
        sessionHeight = 0
        latestSessionPng = null
        val pendingFrame = pendingSessionFrameResult
        pendingSessionFrameResult = null
        try {
            virtualDisplay?.release()
        } catch (e: Exception) {
            // Already released.
        }
        virtualDisplay = null
        try {
            imageReader?.close()
        } catch (e: Exception) {
            // Already closed.
        }
        imageReader = null
        try {
            mediaProjection?.stop()
        } catch (e: Exception) {
            // Already stopped.
        }
        mediaProjection = null
        stopService(Intent(this, ScreenCaptureService::class.java))
        // A frame request still waiting when capture stopped fails
        // plainly instead of hanging.
        pendingFrame?.error(
            "CAPTURE_STOPPED",
            "Screen capture was stopped. Nothing was captured or sent.",
            null,
        )
    }

    // ------------------------------------------------------------------ misc

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_RECORD_AUDIO) return
        val result = pendingVoiceResult ?: return
        pendingVoiceResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (granted) {
            beginRecognition(pendingVoiceLocale, result)
        } else {
            result.error(
                "PERMISSION_DENIED",
                "Microphone permission was denied, so voice input cannot run. " +
                    "Allow the microphone for Mm Freefall, or type instead.",
                null,
            )
        }
    }

    override fun onDestroy() {
        hideFloatingOverlay()
        voiceGeneration++
        voiceDialogActive = false
        cancelVoiceRunnables()
        pendingStartResult = null
        destroyRecognizer(cancelFirst = true)
        cleanupCapture()
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (e: Exception) {
            // Already gone.
        }
        tts = null
        ttsReady = false
        super.onDestroy()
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
        private const val REQUEST_RECORD_AUDIO = 4202
        private const val REQUEST_SCREEN_CAPTURE = 4203
        private const val REQUEST_VOICE_DIALOG = 4204
        private const val CAPTURE_TIMEOUT_MS = 8000L
        // Settle time between destroy() and the next recognizer, and
        // before the one ERROR_CLIENT retry (v0.9.1).
        private const val RECOGNIZER_SETTLE_MS = 300L
        private const val RECOGNIZER_RETRY_MS = 400L
        private const val STOP_FALLBACK_MS = 1800L
        private const val REQUEST_POST_NOTIFICATIONS = 4205
        private const val OVERLAY_POLL_MS = 4000L
    }
}
