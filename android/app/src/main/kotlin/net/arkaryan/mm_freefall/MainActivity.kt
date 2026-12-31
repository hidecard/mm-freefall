package net.arkaryan.mm_freefall

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.util.DisplayMetrics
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
 *  - "mm_freefall/tts": speak/stop the final result summary with the
 *    system [TextToSpeech] engine (v0.5.0, off by default in Dart).
 *  - "mm_freefall/voice" + "mm_freefall/voice_events": push-to-talk with
 *    the system [SpeechRecognizer] (v0.2.0). Partial/final transcripts and
 *    plain errors are streamed to Dart; nothing is faked when no
 *    recognizer is available. Depending on the device, Android's speech
 *    service may process the audio off-device — the Dart UI says so.
 *  - "mm_freefall/screen": screen capture. One-shot by default
 *    (v0.2.0): system MediaProjection consent, exactly one frame,
 *    teardown. With the opt-in "Continuous screen in Live" (v0.6.0,
 *    default OFF in Dart) one consented projection session is kept
 *    for the live session and frames are grabbed on Dart's request
 *    only (interval/private/background/session rules live in Dart);
 *    captureSessionStop, projection stop, or destroy tears it down.
 */
class MainActivity : FlutterActivity() {

    // Voice state.
    private var voiceEvents: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingVoiceLocale: String = "en-US"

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
                    "start" -> {
                        val locale = call.argument<String>("locale") ?: "en-US"
                        startVoice(locale, result)
                    }
                    "stop" -> {
                        stopVoice()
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
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            result.error(
                "UNAVAILABLE",
                "No speech recognizer is available on this device — type instead.",
                null,
            )
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            // Ask once; onRequestPermissionsResult starts or reports back.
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
        stopVoice()
        val speech = SpeechRecognizer.createSpeechRecognizer(this)
        recognizer = speech
        speech.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                sendVoiceEvent("started")
            }

            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}

            override fun onError(error: Int) {
                sendVoiceEvent(
                    "error",
                    code = voiceErrorCode(error),
                    message = voiceErrorMessage(error),
                )
                destroyRecognizer()
            }

            override fun onResults(results: Bundle?) {
                val text = results
                    ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull()
                    .orEmpty()
                sendVoiceEvent("final", text = text)
                destroyRecognizer()
            }

            override fun onPartialResults(partialResults: Bundle?) {
                val text = partialResults
                    ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?.firstOrNull()
                    .orEmpty()
                if (text.isNotEmpty()) sendVoiceEvent("partial", text = text)
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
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
            result.success(null)
        } catch (e: Exception) {
            destroyRecognizer()
            result.error(
                "UNAVAILABLE",
                "Voice input could not start on this device — type instead.",
                null,
            )
        }
    }

    private fun stopVoice() {
        try {
            recognizer?.stopListening()
        } catch (e: Exception) {
            // Best effort; destroy below releases the recognizer anyway.
        }
        destroyRecognizer()
        sendVoiceEvent("stopped")
    }

    private fun destroyRecognizer() {
        try {
            recognizer?.destroy()
        } catch (e: Exception) {
            // Already gone.
        }
        recognizer = null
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
        SpeechRecognizer.ERROR_SERVER -> "NETWORK"
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "LANGUAGE_UNAVAILABLE"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "BUSY"
        else -> "RECOGNIZER_ERROR"
    }

    private fun voiceErrorMessage(error: Int): String = when (error) {
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
            "Microphone permission was denied, so voice input cannot run."
        SpeechRecognizer.ERROR_NO_MATCH,
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
            "No speech was heard. Hold Talk and speak, or type instead."
        SpeechRecognizer.ERROR_NETWORK,
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
        SpeechRecognizer.ERROR_SERVER ->
            "The speech service could not be reached. Check the connection, or type instead."
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
            "That language is not available for voice input on this device."
        else -> "Voice input stopped with an error ($error). Type instead."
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
        destroyRecognizer()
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
        private const val CAPTURE_TIMEOUT_MS = 8000L
    }
}
