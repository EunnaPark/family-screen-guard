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
        private const val VPN_REQUEST_CODE = 100
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingBlocklist: List<String> = emptyList()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        val bl = call.argument<List<String>>("blocklist") ?: emptyList()
                        applyBedtime(call)
                        pendingBlocklist = bl
                        pendingResult = result
                        requestVpnPermission()
                    }
                    "stopVpn" -> {
                        startService(
                            Intent(this, DnsVpnService::class.java).apply { action = "STOP" }
                        )
                        result.success(true)
                    }
                    "updateBlocklist" -> {
                        val bl = call.argument<List<String>>("blocklist") ?: emptyList()
                        DnsVpnService.blocklist = bl.toSet()
                        applyBedtime(call)
                        result.success(true)
                    }
                    "isRunning" -> result.success(DnsVpnService.isRunning)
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

    private fun applyBedtime(call: io.flutter.plugin.common.MethodCall) {
        DnsVpnService.bedtimeStartMin = call.argument<Int>("bedtimeStart") ?: -1
        DnsVpnService.bedtimeEndMin = call.argument<Int>("bedtimeEnd") ?: -1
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
        DnsVpnService.blocklist = pendingBlocklist.toSet()
        startService(Intent(this, DnsVpnService::class.java))
        pendingResult?.success(true)
        pendingResult = null
    }
}
