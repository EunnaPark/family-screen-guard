package com.guardapp.family_screen_guard

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import android.provider.Settings
import java.util.Calendar

object UsageReader {

    fun hasPermission(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /** Opens this app's own usage-access switch where the phone supports it, else the list. */
    fun openSettings(context: Context) {
        val direct = Intent(
            Settings.ACTION_USAGE_ACCESS_SETTINGS,
            android.net.Uri.parse("package:${context.packageName}"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(direct)
        } catch (e: android.content.ActivityNotFoundException) {
            context.startActivity(
                Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        }
    }

    /** Apps on the home screen (package + label), for the parent's app picker. */
    fun installedApps(context: Context): List<Map<String, String>> {
        val pm = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(launcher, 0)
            .map { it.activityInfo.packageName to it.loadLabel(pm).toString() }
            .filter { it.first != context.packageName }
            .distinctBy { it.first }
            .sortedBy { it.second.lowercase() }
            .map { mapOf("package" to it.first, "name" to it.second) }
    }

    /** Every app that can open web pages (Chrome, Samsung Internet, Whale, ...). */
    fun browserPackages(context: Context): List<String> {
        val pm = context.packageManager
        val web = Intent(Intent.ACTION_VIEW, android.net.Uri.parse("https://example.com"))
            .addCategory(Intent.CATEGORY_BROWSABLE)
        @Suppress("DEPRECATION")
        val flags = if (android.os.Build.VERSION.SDK_INT >= 23) PackageManager.MATCH_ALL else 0
        return pm.queryIntentActivities(web, flags)
            .map { it.activityInfo.packageName }
            .filter { it != context.packageName }
            .distinct()
    }

    /** Foreground minutes per package since local midnight (no filtering). */
    fun todayMinutesByPackage(context: Context): Map<String, Int> =
        foregroundMs(context, midnight(0), System.currentTimeMillis())
            .mapValues { (it.value / 60_000L).toInt() }

    /** Local midnight [daysAgo] days before today, in epoch millis. */
    fun midnight(daysAgo: Int): Long = Calendar.getInstance().apply {
        add(Calendar.DAY_OF_YEAR, -daysAgo)
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    // UsageEvents.Event constants (API 28+), spelled out so older SDKs still compile.
    const val MOVE_TO_FOREGROUND = 1
    const val MOVE_TO_BACKGROUND = 2
    const val SCREEN_OFF = 16
    const val KEYGUARD_SHOWN = 17
    const val DEVICE_SHUTDOWN = 26
    const val DEVICE_STARTUP = 27

    @Suppress("DEPRECATION")
    private fun foregroundMs(context: Context, start: Long, end: Long): Map<String, Long> {
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val list = ArrayList<Triple<Int, String, Long>>()
        val events = usm.queryEvents(start, end)
        val e = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            list.add(Triple(e.eventType, e.packageName ?: "", e.timeStamp))
        }
        return foregroundTotals(list, end)
    }

    /** Foreground time per package from (event type, package, time) records, oldest first. */
    fun foregroundTotals(events: List<Triple<Int, String, Long>>, end: Long): Map<String, Long> {
        val resumedAt = HashMap<String, Long>()
        val totalMs = HashMap<String, Long>()
        fun close(pkg: String, at: Long) {
            val t = resumedAt.remove(pkg) ?: return
            if (at > t) totalMs[pkg] = (totalMs[pkg] ?: 0L) + (at - t)
        }
        fun closeAll(at: Long) = resumedAt.keys.toList().forEach { close(it, at) }
        for ((type, pkg, time) in events) {
            when (type) {
                MOVE_TO_FOREGROUND -> {
                    // Only one app is on screen: opening this one ends any other that never
                    // logged its "closed" event.
                    for (other in resumedAt.keys.toList()) if (other != pkg) close(other, time)
                    if (pkg !in resumedAt) resumedAt[pkg] = time
                }
                MOVE_TO_BACKGROUND -> close(pkg, time)
                // Screen off, lock screen, shutdown or restart end whatever was open. Without
                // this, an app open when the phone slept or died counted until midnight.
                SCREEN_OFF, KEYGUARD_SHOWN, DEVICE_SHUTDOWN, DEVICE_STARTUP -> closeAll(time)
            }
        }
        // An app still on screen counts up to the end of the range.
        closeAll(end)
        return totalMs
    }

    /** Foreground minutes per launchable app since local midnight. */
    fun todayUsage(context: Context): List<Map<String, Any>> =
        usage(context, midnight(0), System.currentTimeMillis())

    /** Foreground minutes per launchable app between [start] and [end]. */
    fun usage(context: Context, start: Long, end: Long): List<Map<String, Any>> {
        val pm = context.packageManager
        return foregroundMs(context, start, end).mapNotNull { (pkg, ms) ->
            val minutes = (ms / 60_000L).toInt()
            // Skip the home screen and system UI: they have no launcher entry.
            if (minutes < 1 || pkg == context.packageName ||
                pm.getLaunchIntentForPackage(pkg) == null) return@mapNotNull null
            val name = try {
                pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
            } catch (ex: Exception) { pkg }
            mapOf("package" to pkg, "name" to name, "minutes" to minutes)
        }
    }
}
