package net.arkaryan.mm_freefall

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * Routine daily reminders (v1.2.0), no new dependency.
 *
 * Dart syncs the saved routines' reminder times + already
 * localised notification text over the companion channel;
 * [RoutineReminders.sync] stores them in SharedPreferences (so
 * they survive reboot via [RoutineBootReceiver]) and schedules
 * one inexact AlarmManager alarm per routine
 * (`setAndAllowWhileIdle`, no exact-alarm permission, so a
 * reminder may arrive a few minutes late). When an alarm fires,
 * [RoutineReminderReceiver] posts a notification and schedules
 * the next day. Tapping the notification only opens Mm
 * Freefall, where the in-app due banner asks before anything
 * runs — a reminder never runs a routine by itself.
 */
data class RoutineReminder(
    val name: String,
    val minutes: Int,
    val title: String,
    val body: String,
)

object RoutineReminders {
    private const val PREFS = "mm_freefall_routine_reminders"
    private const val KEY_REMINDERS = "reminders_json"
    private const val KEY_COUNT = "reminder_count"
    private const val REQUEST_BASE = 7300
    const val CHANNEL_ID = "routine_reminders"
    const val EXTRA_NAME = "routine_name"
    const val EXTRA_MINUTES = "routine_minutes"
    const val EXTRA_TITLE = "routine_title"
    const val EXTRA_BODY = "routine_body"
    const val EXTRA_INDEX = "routine_index"

    /** Replaces all scheduled reminders with [reminders]. */
    fun sync(context: Context, reminders: List<RoutineReminder>) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val oldCount = prefs.getInt(KEY_COUNT, 0)
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        // Cancel every previously scheduled slot first, so a
        // deleted/edited routine never fires again.
        for (index in 0 until maxOf(oldCount, reminders.size)) {
            alarmManager.cancel(pendingIntent(context, index, null))
        }
        val json = JSONArray()
        reminders.forEach { reminder ->
            json.put(
                JSONObject()
                    .put("name", reminder.name)
                    .put("minutes", reminder.minutes)
                    .put("title", reminder.title)
                    .put("body", reminder.body),
            )
        }
        prefs.edit()
            .putString(KEY_REMINDERS, json.toString())
            .putInt(KEY_COUNT, reminders.size)
            .apply()
        reminders.forEachIndexed { index, reminder ->
            schedule(context, index, reminder)
        }
    }

    /** Re-schedules from SharedPreferences (after reboot). */
    fun rescheduleStored(context: Context) {
        val reminders = stored(context)
        reminders.forEachIndexed { index, reminder ->
            schedule(context, index, reminder)
        }
    }

    fun stored(context: Context): List<RoutineReminder> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val text = prefs.getString(KEY_REMINDERS, null) ?: return emptyList()
        return try {
            val json = JSONArray(text)
            (0 until json.length()).mapNotNull { i ->
                val entry = json.optJSONObject(i) ?: return@mapNotNull null
                val minutes = entry.optInt("minutes", -1)
                if (minutes !in 0..1439) return@mapNotNull null
                RoutineReminder(
                    name = entry.optString("name"),
                    minutes = minutes,
                    title = entry.optString("title"),
                    body = entry.optString("body"),
                )
            }
        } catch (e: Exception) {
            emptyList()
        }
    }

    /** Next local trigger for [minutes] after now (today if still
     * ahead, else tomorrow). Mirrors Routines.nextReminderAt. */
    fun nextTriggerMillis(minutes: Int, nowMillis: Long = System.currentTimeMillis()): Long {
        val calendar = Calendar.getInstance().apply {
            timeInMillis = nowMillis
            set(Calendar.HOUR_OF_DAY, minutes / 60)
            set(Calendar.MINUTE, minutes % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (calendar.timeInMillis <= nowMillis) {
            calendar.add(Calendar.DAY_OF_YEAR, 1)
        }
        return calendar.timeInMillis
    }

    fun schedule(context: Context, index: Int, reminder: RoutineReminder) {
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        try {
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                nextTriggerMillis(reminder.minutes),
                pendingIntent(context, index, reminder),
            )
        } catch (e: Exception) {
            // A refused alarm must not crash the app; the in-app
            // due banner still asks when the app is open.
        }
    }

    private fun pendingIntent(
        context: Context,
        index: Int,
        reminder: RoutineReminder?,
    ): PendingIntent {
        val intent = Intent(context, RoutineReminderReceiver::class.java).apply {
            action = "net.arkaryan.mm_freefall.ROUTINE_REMINDER.$index"
            if (reminder != null) {
                putExtra(EXTRA_INDEX, index)
                putExtra(EXTRA_NAME, reminder.name)
                putExtra(EXTRA_MINUTES, reminder.minutes)
                putExtra(EXTRA_TITLE, reminder.title)
                putExtra(EXTRA_BODY, reminder.body)
            }
        }
        return PendingIntent.getBroadcast(
            context,
            REQUEST_BASE + index,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** Posts the reminder notification. Tap opens the app only.
     * Permission is requested in-app when a reminder is set; if
     * denied, notify is a no-op and the due banner is the
     * fallback, so the lint permission check is suppressed. */
    @SuppressLint("MissingPermission")
    fun notify(context: Context, index: Int, reminder: RoutineReminder) {
        ensureChannel(context)
        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_NAME, reminder.name)
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            REQUEST_BASE + 500 + index,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(reminder.title)
            .setContentText(reminder.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(reminder.body))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        try {
            NotificationManagerCompat.from(context)
                .notify(REQUEST_BASE + index, notification)
        } catch (e: SecurityException) {
            // Notification permission denied: the in-app due
            // banner is the fallback; never crash for this.
        }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Routine reminders",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description =
                    "Daily routine reminders. Tapping one opens " +
                        "Mm Freefall to confirm; nothing runs by itself."
            },
        )
    }
}

/** Alarm fired: notify, then schedule tomorrow's reminder. */
class RoutineReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val minutes = intent.getIntExtra(RoutineReminders.EXTRA_MINUTES, -1)
        if (minutes !in 0..1439) return
        val index = intent.getIntExtra(RoutineReminders.EXTRA_INDEX, 0)
        val reminder = RoutineReminder(
            name = intent.getStringExtra(RoutineReminders.EXTRA_NAME) ?: "",
            minutes = minutes,
            title = intent.getStringExtra(RoutineReminders.EXTRA_TITLE) ?: "",
            body = intent.getStringExtra(RoutineReminders.EXTRA_BODY) ?: "",
        )
        // Only fire if this reminder is still in the stored list
        // (a routine deleted while the app was closed must not
        // notify or reschedule).
        val stored = RoutineReminders.stored(context)
        val stillSaved = stored.any {
            it.name == reminder.name && it.minutes == reminder.minutes
        }
        if (!stillSaved) return
        RoutineReminders.notify(context, index, reminder)
        RoutineReminders.schedule(context, index, reminder)
    }
}

/** Alarms do not survive reboot; restore them from storage. */
class RoutineBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            RoutineReminders.rescheduleStored(context)
        }
    }
}
