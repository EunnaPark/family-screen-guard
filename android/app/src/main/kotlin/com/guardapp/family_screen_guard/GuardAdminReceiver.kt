package com.guardapp.family_screen_guard

import android.app.admin.DeviceAdminReceiver

/**
 * Admin component for device-owner mode. It is made device owner once, from a computer:
 *   adb shell dpm set-device-owner com.guardapp.family_screen_guard/.GuardAdminReceiver
 */
class GuardAdminReceiver : DeviceAdminReceiver()
