package com.guardapp.family_screen_guard

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.UserManager
import android.util.Log

/**
 * Uninstall protection. Only works once the app is device owner (set up with adb);
 * every call is a no-op otherwise.
 */
object DeviceGuard {
    private const val TAG = "DeviceGuard"

    private val RESTRICTIONS = listOf(
        UserManager.DISALLOW_CONFIG_VPN,       // can't switch the filter's VPN off in Settings
        UserManager.DISALLOW_FACTORY_RESET,    // can't wipe the phone from Settings
        UserManager.DISALLOW_SAFE_BOOT,        // safe mode would disable the app
        UserManager.DISALLOW_ADD_USER,         // a second user would be unfiltered
        UserManager.DISALLOW_CONFIG_DATE_TIME, // moving the clock would dodge bedtime
    )

    private fun dpm(context: Context) =
        context.getSystemService(DevicePolicyManager::class.java)

    private fun admin(context: Context) = ComponentName(context, GuardAdminReceiver::class.java)

    fun isDeviceOwner(context: Context): Boolean =
        dpm(context)?.isDeviceOwnerApp(context.packageName) == true

    /** Idempotent: safe to call on every rules update. Returns whether protection is on. */
    fun applyProtection(context: Context): Boolean {
        if (!isDeviceOwner(context)) return false
        val dpm = dpm(context) ?: return false
        val admin = admin(context)
        dpm.setUninstallBlocked(admin, context.packageName, true)
        RESTRICTIONS.forEach { dpm.addUserRestriction(admin, it) }
        requireAutoTime(dpm, admin, true)
        // Always-on VPN: Android starts the filter at boot and restarts it if it dies.
        // Lockdown stays off so the phone never loses internet if the filter fails.
        try {
            dpm.setAlwaysOnVpnPackage(admin, context.packageName, false)
        } catch (e: Exception) {
            Log.w(TAG, "Always-on VPN not set: ${e.message}")
        }
        return true
    }

    /** Undoes everything and gives up device owner, so the app can be uninstalled again. */
    fun releaseProtection(context: Context) {
        if (!isDeviceOwner(context)) return
        val dpm = dpm(context) ?: return
        val admin = admin(context)
        try {
            dpm.setAlwaysOnVpnPackage(admin, null, false)
        } catch (e: Exception) {
            Log.w(TAG, "Could not clear always-on VPN: ${e.message}")
        }
        RESTRICTIONS.forEach { dpm.clearUserRestriction(admin, it) }
        requireAutoTime(dpm, admin, false)
        dpm.setUninstallBlocked(admin, context.packageName, false)
        @Suppress("DEPRECATION")
        dpm.clearDeviceOwnerApp(context.packageName)
        Log.i(TAG, "Device owner released")
    }

    private fun requireAutoTime(dpm: DevicePolicyManager, admin: ComponentName, on: Boolean) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                // Leave automatic time on when releasing; only force it while protected.
                if (on) dpm.setAutoTimeEnabled(admin, true)
            } else {
                @Suppress("DEPRECATION")
                dpm.setAutoTimeRequired(admin, on)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Auto time not changed: ${e.message}")
        }
    }
}
