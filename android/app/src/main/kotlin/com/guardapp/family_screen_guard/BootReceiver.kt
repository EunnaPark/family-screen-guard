package com.guardapp.family_screen_guard

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.util.Log

/**
 * Brings the filter back after a restart or an app update. Without this it stayed off
 * until someone opened the app, and with it the blocks, limits, check-ins and usage history.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Only system broadcasts start the filter; anything else sent here is ignored.
        if (intent.action !in ACTIONS) return
        if (!DnsVpnService.isWanted(context)) return
        if (VpnService.prepare(context) != null) {
            // The VPN permission was taken away; only the app can ask for it again.
            askToOpenApp(context)
            return
        }
        try {
            context.startForegroundService(Intent(context, DnsVpnService::class.java))
        } catch (e: Exception) {
            Log.w(TAG, "Could not start filter after ${intent.action}: ${e.message}")
            askToOpenApp(context)
        }
    }

    private fun askToOpenApp(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Filter status", NotificationManager.IMPORTANCE_HIGH)
        )
        val open = PendingIntent.getActivity(
            context, 0,
            context.packageManager.getLaunchIntentForPackage(context.packageName),
            PendingIntent.FLAG_IMMUTABLE,
        )
        nm.notify(
            NOTIFICATION_ID,
            Notification.Builder(context, CHANNEL_ID)
                .setContentTitle("Family Screen Guard is off")
                .setContentText("Tap to turn the filter back on.")
                .setSmallIcon(android.R.drawable.ic_lock_lock)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
        )
    }

    companion object {
        private const val TAG = "BootReceiver"
        private const val CHANNEL_ID = "filter_status"
        private const val NOTIFICATION_ID = 7
        private val ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            // Some phones (e.g. HTC, Xiaomi) send this instead after a quick restart.
            "android.intent.action.QUICKBOOT_POWERON",
        )
    }
}
