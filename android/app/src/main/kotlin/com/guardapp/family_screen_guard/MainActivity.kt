package com.guardapp.family_screen_guard

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "com.guardapp.family_screen_guard/vpn"
        private const val USAGE_CHANNEL = "com.guardapp.family_screen_guard/usage"
        private const val GUARD_CHANNEL = "com.guardapp.family_screen_guard/guard"
        private const val SETUP_CHANNEL = "com.guardapp.family_screen_guard/setup"
        private const val VPN_CONSENT_CODE = 102
        private const val VPN_REQUEST_CODE = 100
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingConsent: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        saveFilterConfig(call)
                        DnsVpnService.setWanted(this, true)
                        // Answer an older request instead of leaving its Dart future hanging.
                        pendingResult?.error("SUPERSEDED", "Replaced by a newer request", null)
                        pendingResult = result
                        requestVpnPermission()
                    }
                    "stopVpn" -> {
                        // Protected phones keep the VPN up with no rules (always-on VPN
                        // would restart it anyway).
                        if (DeviceGuard.isDeviceOwner(this)) {
                            DnsVpnService.saveConfig(this, emptyList(), -1, -1)
                            result.success(true)
                            return@setMethodCallHandler
                        }
                        DnsVpnService.setWanted(this, false)
                        startService(
                            Intent(this, DnsVpnService::class.java).apply { action = "STOP" }
                        )
                        result.success(true)
                    }
                    "updateBlocklist" -> {
                        saveFilterConfig(call)
                        // Only sent while the rules want the filter on; this also marks phones
                        // that were already filtering before restarts were handled.
                        DnsVpnService.setWanted(this, true)
                        result.success(true)
                    }
                    "isRunning" -> result.success(DnsVpnService.isRunning)
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GUARD_CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "isDeviceOwner" -> result.success(DeviceGuard.isDeviceOwner(this))
                        "level" -> result.success(DeviceGuard.level(this))
                        "requestAdmin" -> {
                            startActivity(DeviceGuard.adminRequestIntent(this))
                            result.success(true)
                        }
                        "setIdentity" -> {
                            DeviceStatus.saveIdentity(
                                this,
                                call.argument<String>("parentUid")!!,
                                call.argument<String>("deviceId")!!,
                            )
                            result.success(true)
                        }
                        "applyProtection" -> result.success(DeviceGuard.applyProtection(this))
                        "releaseProtection" -> {
                            DeviceGuard.releaseProtection(this)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("GUARD_ERROR", e.message, null)
                }
            }

        // Setup checklist: permission status and one-tap requests.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SETUP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasVpnPermission" -> result.success(VpnService.prepare(this) == null)
                    "requestVpnPermission" -> {
                        val intent = VpnService.prepare(this)
                        if (intent == null) {
                            result.success(true)
                        } else {
                            pendingConsent?.success(false)
                            pendingConsent = result
                            startActivityForResult(intent, VPN_CONSENT_CODE)
                        }
                    }
                    "canShowBlockScreen" -> result.success(AppBlocker.canShowScreen(this))
                    "isAlwaysOnVpn" -> result.success(DnsVpnService.isAlwaysOn(this))
                    "openVpnSettings" -> {
                        startActivity(Intent(android.provider.Settings.ACTION_VPN_SETTINGS))
                        result.success(true)
                    }
                    "openBlockScreenSettings" -> {
                        // Android's "Display over other apps" switch for this app.
                        startActivity(Intent(
                            android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            android.net.Uri.parse("package:$packageName"),
                        ))
                        result.success(true)
                    }
                    "notificationsEnabled" -> result.success(
                        getSystemService(android.app.NotificationManager::class.java)
                            .areNotificationsEnabled()
                    )
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, USAGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(UsageReader.hasPermission(this))
                    "openSettings" -> {
                        UsageReader.openSettings(this)
                        result.success(true)
                    }
                    "installedApps" -> Thread {
                        val data = try { UsageReader.installedApps(this) } catch (e: Exception) { null }
                        runOnUiThread {
                            if (data == null) result.error("APPS_ERROR", "Could not list apps", null)
                            else result.success(data)
                        }
                    }.start()
                    "limitStatus" -> Thread {
                        val data = try { DnsVpnService.limitStatus(this) } catch (e: Exception) { null }
                        runOnUiThread {
                            if (data == null) result.error("USAGE_ERROR", "Could not read limits", null)
                            else result.success(data)
                        }
                    }.start()
                    "todayUsage" -> Thread {
                        val data = try { UsageReader.todayUsage(this) } catch (e: Exception) { null }
                        runOnUiThread {
                            if (data == null) result.error("USAGE_ERROR", "Could not read usage", null)
                            else result.success(data)
                        }
                    }.start()
                    else -> result.notImplemented()
                }
            }
    }

    private fun saveFilterConfig(call: io.flutter.plugin.common.MethodCall) {
        DnsVpnService.saveConfig(
            this,
            call.argument<List<String>>("blocklist") ?: emptyList(),
            call.argument<Int>("bedtimeStart") ?: -1,
            call.argument<Int>("bedtimeEnd") ?: -1,
            org.json.JSONArray(call.argument<List<Any>>("limits") ?: emptyList<Any>()).toString(),
        )
    }

    private fun requestVpnPermission() {
        val intent = VpnService.prepare(this)
        if (intent == null) {
            // Already granted
            launchVpnService()
        } else {
            startActivityForResult(intent, VPN_REQUEST_CODE)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_CONSENT_CODE) {
            pendingConsent?.success(resultCode == Activity.RESULT_OK)
            pendingConsent = null
            return
        }
        if (requestCode == VPN_REQUEST_CODE) {
            if (resultCode == Activity.RESULT_OK) {
                launchVpnService()
            } else {
                pendingResult?.error("PERMISSION_DENIED", "VPN permission denied", null)
                pendingResult = null
            }
        }
    }

    private fun launchVpnService() {
        startService(Intent(this, DnsVpnService::class.java))
        pendingResult?.success(true)
        pendingResult = null
    }
}
