package com.guardapp.family_screen_guard

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.UserManager
import android.util.Log

/**
 * Uninstall protection: device admin (one tap) or, if set up with adb, device owner
 * (which adds always-on VPN and the Settings restrictions below).
 */
object DeviceGuard {
    private const val TAG = "DeviceGuard"
    private const val PREFS = "device_guard"

    private val RESTRICTIONS = listOfNotNull(
        UserManager.DISALLOW_CONFIG_VPN,       // can't switch the filter's VPN off in Settings
        UserManager.DISALLOW_FACTORY_RESET,    // can't wipe the phone from Settings
        UserManager.DISALLOW_SAFE_BOOT,        // safe mode would disable the app
        UserManager.DISALLOW_ADD_USER,         // a second user would be unfiltered
        UserManager.DISALLOW_CONFIG_DATE_TIME, // moving the clock would dodge bedtime
        // Private DNS would send lookups past the filter.
        if (Build.VERSION.SDK_INT >= 29) UserManager.DISALLOW_CONFIG_PRIVATE_DNS else null,
    )

    private fun dpm(context: Context) =
        context.getSystemService(DevicePolicyManager::class.java)

    private fun admin(context: Context) = ComponentName(context, GuardAdminReceiver::class.java)

    fun isDeviceOwner(context: Context): Boolean =
        dpm(context)?.isDeviceOwnerApp(context.packageName) == true

    fun isAdminActive(context: Context): Boolean =
        dpm(context)?.isAdminActive(admin(context)) == true

    /** "owner", "admin" or "none". */
    fun level(context: Context): String = when {
        isDeviceOwner(context) -> "owner"
        isAdminActive(context) -> "admin"
        else -> "none"
    }

    /** System dialog that turns on device admin (one tap, no computer needed). */
    fun adminRequestIntent(context: Context): android.content.Intent =
        android.content.Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
            .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, admin(context))
            .putExtra(
                DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                "Lets your parent keep Family Screen Guard on this phone. " +
                    "The app can't be removed while this is on.",
            )

    /** True once, right after this app switched its own admin off (not tampering). */
    fun consumeReleasing(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val releasing = prefs.getBoolean("releasing", false)
        if (releasing) prefs.edit().putBoolean("releasing", false).apply()
        return releasing
    }

    /** Idempotent: safe to call on every rules update. Returns whether protection is on. */
    fun applyProtection(context: Context): Boolean {
        if (!isDeviceOwner(context)) return false
        val dpm = dpm(context) ?: return false
        val admin = admin(context)
        dpm.setUninstallBlocked(admin, context.packageName, true)
        RESTRICTIONS.forEach { dpm.addUserRestriction(admin, it) }
        requireAutoTime(dpm, admin, true)
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                // "Automatic": uses the filter's DNS; a custom Private DNS host is dropped.
                dpm.setGlobalPrivateDnsModeOpportunistic(admin)
            } catch (e: Exception) {
                Log.w(TAG, "Private DNS not reset: ${e.message}")
            }
        }
        // Always-on VPN: Android starts the filter at boot and restarts it if it dies.
        // Lockdown stays off so the phone never loses internet if the filter fails.
        try {
            dpm.setAlwaysOnVpnPackage(admin, context.packageName, false)
        } catch (e: Exception) {
            Log.w(TAG, "Always-on VPN not set: ${e.message}")
        }
        return true
    }

    /** Undoes everything and gives up admin / device owner, so the app can be uninstalled. */
    fun releaseProtection(context: Context) {
        val dpm = dpm(context) ?: return
        if (!isAdminActive(context)) return
        // Removing our own admin fires onDisabled; mark it so it isn't reported as tampering.
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean("releasing", true).commit()
        if (!isDeviceOwner(context)) {
            dpm.removeActiveAdmin(admin(context))
            return
        }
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
        // Some Android versions leave the plain admin on; drop it so uninstall works.
        try {
            if (isAdminActive(context)) dpm.removeActiveAdmin(admin)
        } catch (e: Exception) {
            Log.w(TAG, "Could not remove admin: ${e.message}")
        }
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
