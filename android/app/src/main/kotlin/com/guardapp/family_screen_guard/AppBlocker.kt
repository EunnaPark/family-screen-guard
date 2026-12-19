package com.guardapp.family_screen_guard

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import android.provider.Settings
import android.util.Log

/**
 * Cutting an app's internet isn't enough on its own: a video that's already streaming
 * keeps playing from its open connection and buffer. So while an app is over its limit
 * (or blocked), opening it brings up the "time's up" screen instead.
 */
object AppBlocker {
    private const val TAG = "AppBlocker"

    /** Package -> app name shown on the screen, for apps that are over their limit now. */
    @Volatile var blocked: Map<String, String> = emptyMap()

    // Foreground tracking from usage events, read incrementally.
    private var cursor = 0L
    private var foreground: String? = null

    /** Needed to open the screen from the background on Android 10+. */
    fun canShowScreen(context: Context): Boolean = Settings.canDrawOverlays(context)

    /** Called every few seconds by the filter service. Cheap when nothing is blocked. */
    fun check(context: Context) {
        val current = blocked
        if (current.isEmpty()) return
        val power = context.getSystemService(PowerManager::class.java)
        if (power?.isInteractive == false) return // screen off
        if (!UsageReader.hasPermission(context)) return
        val pkg = foregroundPackage(context) ?: return
        val name = current[pkg] ?: return
        if (!canShowScreen(context)) return
        try {
            context.startActivity(
                Intent(context, BlockActivity::class.java)
                    .putExtra(BlockActivity.EXTRA_APP_NAME, name)
                    .putExtra(BlockActivity.EXTRA_PACKAGE, pkg)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            )
            foreground = context.packageName // until the next event says otherwise
        } catch (e: Exception) {
            Log.w(TAG, "Could not show time's-up screen: ${e.message}")
        }
    }

    @Suppress("DEPRECATION")
    @Synchronized
    private fun foregroundPackage(context: Context): String? {
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val now = System.currentTimeMillis()
        // First run: look back far enough to find an app opened a while ago.
        val from = if (cursor == 0L) now - 6 * 60 * 60 * 1000L else cursor
        val events = usm.queryEvents(from, now)
        val e = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            when (e.eventType) {
                UsageEvents.Event.MOVE_TO_FOREGROUND -> foreground = e.packageName
                UsageEvents.Event.MOVE_TO_BACKGROUND ->
                    if (foreground == e.packageName) foreground = null
            }
            cursor = e.timeStamp + 1
        }
        if (cursor < from) cursor = from
        return foreground
    }
}
