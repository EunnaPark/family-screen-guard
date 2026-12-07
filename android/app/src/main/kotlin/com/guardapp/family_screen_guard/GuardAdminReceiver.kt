package com.guardapp.family_screen_guard

import android.app.admin.DeviceAdminReceiver
import android.content.Context
import android.content.Intent

/**
 * Admin component. Two levels:
 *  - Device admin (one tap in the app): the app can't be uninstalled, force-stopped or
 *    cleared until admin is switched off in Settings, and switching it off alerts the parent.
 *  - Device owner (optional, set up with a computer):
 *      adb shell dpm set-device-owner com.guardapp.family_screen_guard/.GuardAdminReceiver
 */
class GuardAdminReceiver : DeviceAdminReceiver() {

    override fun onDisableRequested(context: Context, intent: Intent): CharSequence =
        "Your parent will be notified if you turn this off."

    override fun onDisabled(context: Context, intent: Intent) {
        // The app turning itself off at the parent's request is not tampering.
        if (DeviceGuard.consumeReleasing(context)) return
        val pending = goAsync()
        Thread {
            try {
                DeviceStatus.tampered(context, "admin_disabled")
            } finally {
                pending.finish()
            }
        }.start()
    }
}
