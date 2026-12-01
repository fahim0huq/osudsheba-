package com.medisathi.bd.osudsheba

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.View
import android.view.WindowManager

// Opening the alarm screen while the phone is in use.
//
// Android opens a full-screen alarm by itself only on a locked phone or a dark screen; while
// the phone is unlocked and in use it only shows a pop-up notification. With "Appear on top"
// (display over other apps) allowed, the app may open its own screen from the background: at
// each dose time this receiver opens the alarm screen exactly as a tap on the notification
// would (same action and payload). The app sends the times (next 3 days) after every alarm
// rebuild; nothing is opened without "Appear on top", and a locked phone keeps the normal
// full-screen alarm.
object AlarmLaunches {
    private const val PREFS = "alarm_launches"
    private const val SCHEDULED = "scheduled"
    private const val EXTRA = "extra"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun pending(c: Context, id: Int, payload: String?, at: Long): PendingIntent {
        val i = Intent(c, AlarmLaunchReceiver::class.java)
            .putExtra("notificationId", id)
            .putExtra("payload", payload)
            .putExtra("at", at)
        return PendingIntent.getBroadcast(c, id, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun set(c: Context, id: Int, at: Long, payload: String) {
        if (at <= System.currentTimeMillis()) return
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi = pending(c, id, payload, at)
        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()) {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
            } else {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
            }
        } catch (_: Exception) {
        }
    }

    private fun cancel(c: Context, id: Int) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(pending(c, id, null, 0))
    }

    private fun ids(c: Context, key: String): MutableSet<String> = HashSet(prefs(c).getStringSet(key, emptySet())!!)

    /** Replaces every scheduled launch with [items] ({id, at, payload}). */
    fun sync(c: Context, items: List<Map<*, *>>) {
        for (id in ids(c, SCHEDULED)) cancel(c, id.toInt())
        val kept = HashSet<String>()
        for (m in items) {
            val id = (m["id"] as? Number)?.toInt() ?: continue
            val at = (m["at"] as? Number)?.toLong() ?: continue
            val payload = m["payload"] as? String ?: continue
            set(c, id, at, payload)
            kept.add(id.toString())
        }
        prefs(c).edit().putStringSet(SCHEDULED, kept).apply()
    }

    /** One extra launch (a snooze), kept apart from [sync]. */
    fun add(c: Context, id: Int, at: Long, payload: String) {
        set(c, id, at, payload)
        prefs(c).edit().putStringSet(EXTRA, ids(c, EXTRA).apply { add(id.toString()) }).apply()
    }

    fun remove(c: Context, id: Int) {
        cancel(c, id)
        prefs(c).edit().putStringSet(EXTRA, ids(c, EXTRA).apply { remove(id.toString()) }).apply()
    }

    fun clearAll(c: Context) {
        for (id in ids(c, SCHEDULED) + ids(c, EXTRA)) cancel(c, id.toInt())
        prefs(c).edit().clear().apply()
    }
}

class AlarmLaunchReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val payload = intent.getStringExtra("payload") ?: return
        val id = intent.getIntExtra("notificationId", 0)
        // Too late (the phone was off): the notification is enough.
        if (System.currentTimeMillis() - intent.getLongExtra("at", 0) > 5 * 60 * 1000) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(context)) return
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        // Locked or dark: Android's own full-screen alarm opens it.
        if (!power.isInteractive || keyguard.isKeyguardLocked) return

        val open = Intent(context, MainActivity::class.java)
            .setAction("SELECT_NOTIFICATION")
            .putExtra("payload", payload)
            .putExtra("notificationId", id)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

        // Android 15+ lets an app with "Appear on top" open a screen from the background only
        // while it shows something on top: a 1-pixel invisible view, removed right after.
        val overlay = showTinyOverlay(context)
        try {
            context.startActivity(open)
        } catch (_: Exception) {
            // Not allowed on this phone: the notification is still there.
        } finally {
            if (overlay != null) {
                Handler(Looper.getMainLooper()).postDelayed({
                    try {
                        (context.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(overlay)
                    } catch (_: Exception) {
                    }
                }, 2000)
            }
        }
    }

    private fun showTinyOverlay(context: Context): View? = try {
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
        val params = WindowManager.LayoutParams(
            1, 1, type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT,
        )
        View(context.applicationContext).also { wm.addView(it, params) }
    } catch (_: Exception) {
        null
    }
}
