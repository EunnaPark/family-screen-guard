package com.guardapp.family_screen_guard

import android.content.Context
import android.util.Log
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Keeps the parent's usage history complete without the app being open: every check-in
 * uploads today's usage, and once per day yesterday's final totals (the last minutes
 * before midnight would otherwise be lost).
 */
object UsageHistory {
    private const val TAG = "UsageHistory"
    private const val PREFS = "usage_history"

    private fun dayKey(millis: Long): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(millis))

    /** What was last uploaded for today, so unchanged minutes aren't sent again. */
    @Volatile private var lastSent: String? = null

    /**
     * Near-live usage for the parent: called every minute, uploads today's usage only
     * when a minute count changed (so nothing is sent while the phone sits idle).
     * Blocking; run off the main thread.
     */
    fun reportIfChanged(context: Context) {
        if (!UsageReader.hasPermission(context)) return
        try {
            val today = UsageReader.midnight(0)
            val apps = UsageReader.usage(context, today, System.currentTimeMillis())
            val signature = dayKey(today) + apps.sortedBy { it["package"] as String }
                .joinToString { "${it["package"]}=${it["minutes"]}" }
            if (signature == lastSent) return
            if (DeviceStatus.reportUsage(context, dayKey(today), apps)) lastSent = signature
        } catch (e: Exception) {
            Log.w(TAG, "Live usage report failed: ${e.message}")
        }
    }

    /** Blocking; run off the main thread. */
    fun report(context: Context) {
        if (!UsageReader.hasPermission(context)) return
        try {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val yesterday = UsageReader.midnight(1)
            val yesterdayKey = dayKey(yesterday)
            // "finalized2": days saved by the old counting (which could add hours for an app
            // left open when the phone slept) are recalculated once, up to 3 days back.
            if (prefs.getString("finalized2", null) != yesterdayKey) {
                val back = if (prefs.getString("finalized2", null) == null) 3 else 1
                var ok = true
                for (daysAgo in back downTo 1) {
                    val start = UsageReader.midnight(daysAgo)
                    val apps = UsageReader.usage(context, start, UsageReader.midnight(daysAgo - 1))
                    // An empty day is skipped rather than written as zero: the phone may have
                    // been off, or Android may have pruned the events.
                    if (apps.isNotEmpty() && !DeviceStatus.reportUsage(context, dayKey(start), apps)) ok = false
                }
                if (ok) prefs.edit().putString("finalized2", yesterdayKey).apply()
            }
            lastSent = null // the check-in always uploads, as a safety net
            reportIfChanged(context)
        } catch (e: Exception) {
            Log.w(TAG, "Usage history report failed: ${e.message}")
        }
    }
}
