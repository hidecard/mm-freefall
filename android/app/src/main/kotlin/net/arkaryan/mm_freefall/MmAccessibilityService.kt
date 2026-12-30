package net.arkaryan.mm_freefall

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.view.accessibility.AccessibilityEvent

/**
 * Mm Freefall accessibility service.
 *
 * It only performs gestures and global actions the user approved in the
 * app (Drive/Background mode, after consent). It does not read screen
 * content: the service config sets canRetrieveWindowContent=false.
 */
class MmAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // No screen reading in v0.1.0; events are ignored on purpose.
    }

    override fun onInterrupt() {
        // Nothing to interrupt: gestures are short and user-triggered.
    }

    fun tap(x: Float, y: Float): Boolean {
        val path = Path().apply { moveTo(x, y) }
        val stroke = GestureDescription.StrokeDescription(path, 0L, 80L)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        return dispatchGesture(gesture, null, null)
    }

    fun swipe(x1: Float, y1: Float, x2: Float, y2: Float, durationMs: Long): Boolean {
        val path = Path().apply {
            moveTo(x1, y1)
            lineTo(x2, y2)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        return dispatchGesture(gesture, null, null)
    }

    /** Scrolls the current screen; [amount] 1.0 is one comfortable page step. */
    fun scroll(down: Boolean, amount: Float): Boolean {
        val metrics = resources.displayMetrics
        val cx = metrics.widthPixels / 2f
        val height = metrics.heightPixels.toFloat()
        val distance = (height * 0.45f * amount.coerceIn(0.1f, 1.5f))
        val startY = if (down) height * 0.72f else height * 0.28f
        val endY = if (down) startY - distance else startY + distance
        return swipe(cx, startY, cx, endY.coerceIn(0f, height), 300L)
    }

    fun global(action: String): Boolean {
        val code = when (action) {
            "back" -> GLOBAL_ACTION_BACK
            "home" -> GLOBAL_ACTION_HOME
            "recents" -> GLOBAL_ACTION_RECENTS
            else -> return false
        }
        return performGlobalAction(code)
    }

    companion object {
        @Volatile
        var instance: MmAccessibilityService? = null
            private set
    }
}
