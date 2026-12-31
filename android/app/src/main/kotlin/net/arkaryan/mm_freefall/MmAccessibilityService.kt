package net.arkaryan.mm_freefall

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.graphics.Rect
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Mm Freefall accessibility service.
 *
 * It only acts on steps the user approved in the app (Drive/Background
 * mode, after consent): gestures, global actions, clicking a named
 * target, and typing into the focused field.
 *
 * Since v0.5.0 the config sets canRetrieveWindowContent=true because
 * finding a named target ("click Search") and the focused field needs
 * the visible node tree. The labels are read on this device only, at
 * the moment of that step, just to find the target. Screen content is
 * never sent anywhere, stored, or read between steps (accessibility
 * events are ignored). Typing into a password field is always refused.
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
        // Events are ignored on purpose: the node tree is only looked
        // at during a user-approved click-target / type step.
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

    /**
     * Clicks the visible node whose text or content description
     * matches [target] (case-insensitive; exact match preferred over
     * contains). Clicks the node itself or its nearest clickable,
     * enabled ancestor; if none exists, taps the node's on-screen
     * location. Returns a plain code for the Dart side:
     * "clicked", "tapped", "not_found", "disabled", "no_window" or
     * "click_refused". Labels are read on-device only.
     */
    fun clickTarget(target: String): String {
        val needle = target.trim()
        if (needle.isEmpty()) return "not_found"
        val root = rootInActiveWindow ?: return "no_window"
        var best: AccessibilityNodeInfo? = null
        var bestScore = -1
        var visited = 0
        val stack = ArrayList<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty() && visited < MAX_NODES) {
            val node = stack.removeAt(stack.size - 1)
            visited++
            for (i in 0 until node.childCount) {
                node.getChild(i)?.let { stack.add(it) }
            }
            if (node === root) continue
            val score = matchScore(node, needle)
            if (score > bestScore) {
                // Keep only the best candidate; release the previous.
                @Suppress("DEPRECATION")
                best?.recycle()
                best = node
                bestScore = score
            } else {
                @Suppress("DEPRECATION")
                node.recycle()
            }
        }
        // Release anything left unvisited when the cap was hit.
        while (stack.isNotEmpty()) {
            @Suppress("DEPRECATION")
            stack.removeAt(stack.size - 1).recycle()
        }
        val match = best
        if (match == null || bestScore < 0) {
            @Suppress("DEPRECATION")
            match?.recycle()
            @Suppress("DEPRECATION")
            root.recycle()
            return "not_found"
        }
        var ancestor: AccessibilityNodeInfo? = null
        try {
            var current: AccessibilityNodeInfo? = match
            var hops = 0
            while (current != null && hops <= MAX_ANCESTOR_HOPS) {
                if (current.isClickable) {
                    if (current !== match && current !== root) {
                        ancestor = current
                    }
                    if (!current.isEnabled) return "disabled"
                    val ok = current.performAction(
                        AccessibilityNodeInfo.ACTION_CLICK,
                    )
                    return if (ok) "clicked" else "click_refused"
                }
                val parent = current.parent
                if (current !== match && current !== root) {
                    @Suppress("DEPRECATION")
                    current.recycle()
                }
                current = parent
                hops++
            }
            // No clickable ancestor: tap where the label is, like a
            // finger would. Bounds must be real and visible.
            val bounds = Rect()
            match.getBoundsInScreen(bounds)
            if (bounds.width() <= 0 || bounds.height() <= 0) {
                return "click_refused"
            }
            val tapped = tap(bounds.centerX().toFloat(), bounds.centerY().toFloat())
            return if (tapped) "tapped" else "click_refused"
        } finally {
            @Suppress("DEPRECATION")
            ancestor?.recycle()
            @Suppress("DEPRECATION")
            match.recycle()
            @Suppress("DEPRECATION")
            root.recycle()
        }
    }

    /** 2 = exact label match, 1 = contains, -1 = no visible match. */
    private fun matchScore(node: AccessibilityNodeInfo, needle: String): Int {
        if (!node.isVisibleToUser) return -1
        var score = -1
        for (label in listOf(node.text, node.contentDescription)) {
            val text = label?.toString()?.trim().orEmpty()
            if (text.isEmpty()) continue
            when {
                text.equals(needle, ignoreCase = true) -> score = maxOf(score, 2)
                text.contains(needle, ignoreCase = true) ->
                    score = maxOf(score, 1)
            }
        }
        return score
    }

    /**
     * Sets [text] on the focused editable field (ACTION_SET_TEXT,
     * replacing its previous text). No clipboard fallback: if Android
     * refuses, that is reported plainly. Password fields are always
     * refused. Returns "typed", "password", "no_field",
     * "not_editable", "no_window" or "set_text_refused".
     */
    fun typeText(text: String): String {
        val root = rootInActiveWindow ?: return "no_window"
        try {
            val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                ?: findFocusedEditable(root)
                ?: return "no_field"
            try {
                if (focused.isPassword) return "password"
                if (!focused.isEditable) return "not_editable"
                val args = Bundle().apply {
                    putCharSequence(
                        AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                        text,
                    )
                }
                val ok = focused.performAction(
                    AccessibilityNodeInfo.ACTION_SET_TEXT,
                    args,
                )
                return if (ok) "typed" else "set_text_refused"
            } finally {
                if (focused !== root) {
                    @Suppress("DEPRECATION")
                    focused.recycle()
                }
            }
        } finally {
            @Suppress("DEPRECATION")
            root.recycle()
        }
    }

    /** Fallback when findFocus returns nothing: a focused editable node. */
    private fun findFocusedEditable(
        root: AccessibilityNodeInfo,
    ): AccessibilityNodeInfo? {
        var found: AccessibilityNodeInfo? = null
        var visited = 0
        val stack = ArrayList<AccessibilityNodeInfo>()
        for (i in 0 until root.childCount) {
            root.getChild(i)?.let { stack.add(it) }
        }
        while (stack.isNotEmpty() && visited < MAX_NODES) {
            val node = stack.removeAt(stack.size - 1)
            visited++
            if (found == null && node.isFocused && node.isEditable) {
                found = node
                continue
            }
            for (i in 0 until node.childCount) {
                node.getChild(i)?.let { stack.add(it) }
            }
            @Suppress("DEPRECATION")
            node.recycle()
        }
        while (stack.isNotEmpty()) {
            @Suppress("DEPRECATION")
            stack.removeAt(stack.size - 1).recycle()
        }
        return found
    }

    companion object {
        private const val MAX_NODES = 2000
        private const val MAX_ANCESTOR_HOPS = 8

        @Volatile
        var instance: MmAccessibilityService? = null
            private set
    }
}
