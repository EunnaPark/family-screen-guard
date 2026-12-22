package com.guardapp.family_screen_guard

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.VpnService
import android.os.Build
import android.system.OsConstants
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress

class DnsVpnService : VpnService() {

    private var vpnInterface: ParcelFileDescriptor? = null
    private var running = false
    private var workerThread: Thread? = null
    private var heartbeat: java.util.concurrent.ScheduledExecutorService? = null

    companion object {
        private const val TAG = "DnsVpnService"
        private const val CHANNEL_ID = "dns_vpn_channel"
        private const val NOTIFICATION_ID = 1
        private const val DNS_PORT = 53
        // Must not overlap the home network: many routers (Shaw, Rogers, Xfinity) use
        // 10.0.0.1, and taking that address cuts the phone off from its gateway.
        private const val FAKE_DNS_IP = "10.215.173.2"
        private const val VPN_ADDRESS = "10.215.173.1"
        private val UPSTREAM_DNS = listOf("8.8.8.8", "1.1.1.1")

        @Volatile var isRunning = false

        /** The running service, so the app can ask Android whether it's set as always-on. */
        @Volatile private var instance: DnsVpnService? = null

        /**
         * Whether Android's "Always-on VPN" is set for this app, which makes Android start
         * the filter at every boot and restart it if it's killed. Remembers the last answer
         * for when the filter isn't running. Always true before Android 10 (can't be checked).
         */
        fun isAlwaysOn(context: Context): Boolean {
            if (android.os.Build.VERSION.SDK_INT < 29) return true
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val live = instance?.isAlwaysOn ?: return prefs.getBoolean("alwaysOn", false)
            prefs.edit().putBoolean("alwaysOn", live).apply()
            return live
        }
        @Volatile var blocklist: Set<String> = emptySet()
        // Minutes since midnight; -1 = bedtime off. Checked per lookup so bedtime
        // starts and ends on time even if the Flutter app is killed.
        @Volatile var bedtimeStartMin = -1
        @Volatile var bedtimeEndMin = -1

        /**
         * A daily time limit: once [packages] reach [minutes] today, [domains] are blocked.
         * [minutes] 0 means blocked all day.
         */
        data class AppLimit(
            val name: String,
            val packages: List<String>,
            val domains: List<String>,
            val minutes: Int,
        )
        @Volatile var limits: List<AppLimit> = emptyList()
        /** Domains of apps whose limit is used up today. */
        const val BROWSERS_MARKER = "@browsers"

        /**
         * Encrypted-DNS services. A browser's "Secure DNS" or Android's "Private DNS" would
         * send lookups straight to them, past this filter, so every block and limit would
         * stop working. Their names are refused here, so turning those settings on just
         * breaks the internet instead. use-application-dns.net is Firefox's signal: a
         * refusal makes Firefox switch its own encrypted DNS off.
         */
        val DNS_BYPASS: Set<String> = setOf(
            "use-application-dns.net",
            "dns.google", "dns.google.com", "8888.google", "dns64.dns.google",
            "cloudflare-dns.com", "one.one.one.one", "1dot1dot1dot1.cloudflare-dns.com",
            "dns.quad9.net", "dns9.quad9.net", "dns10.quad9.net", "dns11.quad9.net",
            "doh.opendns.com", "dns.opendns.com", "doh.familyshield.opendns.com",
            "dns.umbrella.com", "adguard-dns.com", "adguard-dns.io", "dns.adguard.com",
            "nextdns.io", "cleanbrowsing.org", "controld.com", "dns.sb",
            "mullvad.net", "dns0.eu", "wikimedia-dns.org", "canadianshield.cira.ca",
            "dns.alidns.com", "doh.pub", "dot.pub", "doh.360.cn", "dns.twnic.tw",
            "public.dns.iij.jp", "doh.libredns.gr", "ordns.he.net", "doh.xfinity.com",
            "dns.switch.ch", "dns.digitale-gesellschaft.ch", "dns.njal.la",
            "doh.ffmuc.net", "dns.brahma.world", "family.dns.mullvad.net",
        )

        @Volatile var limitBlocked: Set<String> = emptySet()
        /** Apps (by uid) whose limit is used up today: all their lookups fail, so they go offline. */
        @Volatile var limitBlockedUids: Set<Int> = emptySet()
        private const val LIMIT_CHANNEL_ID = "time_limits"

        private const val PREFS = "dns_filter"

        // Persisted so a service restarted by Android (START_STICKY) keeps enforcing the
        // last rules even if the Flutter side never runs again.
        fun saveConfig(
            context: Context, list: List<String>, start: Int, end: Int, limitsJson: String = "[]",
        ) {
            blocklist = list.toSet()
            bedtimeStartMin = start
            bedtimeEndMin = end
            limits = parseLimits(limitsJson)
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putStringSet("blocklist", list.toSet())
                .putInt("bedtimeStart", start)
                .putInt("bedtimeEnd", end)
                .putString("limits", limitsJson)
                .apply()
            // Apply a new or changed limit right away instead of at the next minute tick.
            val app = context.applicationContext
            Thread { checkLimits(app) }.start()
        }

        /**
         * Whether the parent's rules want the filter running. Set by the app (not by the
         * notification's Stop button), so a restart brings back exactly what the parent chose.
         */
        fun setWanted(context: Context, wanted: Boolean) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean("wanted", wanted).apply()
        }

        fun isWanted(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean("wanted", false)

        private fun parseLimits(json: String): List<AppLimit> = try {
            val arr = org.json.JSONArray(json)
            (0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                fun strings(key: String) = o.getJSONArray(key).let { a ->
                    (0 until a.length()).map { a.getString(it).lowercase() }
                }
                AppLimit(o.getString("name"), strings("packages"), strings("domains"), o.getInt("minutes"))
            }
        } catch (e: Exception) {
            Log.w(TAG, "Bad limits config: ${e.message}")
            emptyList()
        }

        /** The packages a limit covers; "@browsers" means every browser installed now. */
        private fun packagesOf(limit: AppLimit, browsers: () -> List<String>): List<String> =
            limit.packages.flatMap { if (it == BROWSERS_MARKER) browsers() else listOf(it) }.distinct()

        /**
         * Today's standing for each rule, for the child's "time left" card: the same math the
         * blocker uses, so the number shown is the number that cuts the app off. Each entry:
         * name, minutes (0 = blocked all day), used (minutes today; -1 if usage can't be read).
         * Blocking; run off the main thread.
         */
        fun limitStatus(context: Context): List<Map<String, Any>> {
            if (limits.isEmpty()) loadConfig(context)
            val current = limits
            if (current.isEmpty()) return emptyList()
            val used = if (UsageReader.hasPermission(context)) {
                try { UsageReader.todayMinutesByPackage(context) } catch (e: Exception) { null }
            } else null
            val browsers by lazy { UsageReader.browserPackages(context) }
            return current.map { limit ->
                val packages = packagesOf(limit) { browsers }
                mapOf(
                    "name" to limit.name,
                    "minutes" to limit.minutes,
                    "used" to (used?.let { u -> packages.sumOf { u[it] ?: 0 } } ?: -1),
                )
            }
        }

        /** Re-reads today's usage and updates [limitBlocked]. Blocking; run off the main thread. */
        fun checkLimits(context: Context) {
            val current = limits
            if (current.isEmpty()) {
                limitBlocked = emptySet()
                limitBlockedUids = emptySet()
                AppBlocker.blocked = emptyMap()
                return
            }
            // Blocked apps (0 minutes) don't need usage data; time limits do.
            val used: Map<String, Int>? =
                if (current.any { it.minutes > 0 } && UsageReader.hasPermission(context)) {
                    try {
                        UsageReader.todayMinutesByPackage(context)
                    } catch (e: Exception) {
                        Log.w(TAG, "Usage read failed: ${e.message}")
                        return
                    }
                } else null
            val blocked = HashSet<String>()
            val blockedUids = HashSet<Int>()
            val blockedApps = HashMap<String, String>()
            val browsers by lazy { UsageReader.browserPackages(context) }
            for (limit in current) {
                val packages = packagesOf(limit) { browsers }
                val reached = when {
                    limit.minutes <= 0 -> true
                    used == null -> false
                    else -> packages.sumOf { used[it] ?: 0 } >= limit.minutes
                }
                if (reached) {
                    blocked.addAll(limit.domains)
                    for (pkg in packages) {
                        try {
                            blockedUids.add(context.packageManager.getApplicationInfo(pkg, 0).uid)
                            blockedApps[pkg] = limit.name
                        } catch (e: Exception) {
                            // Not installed on this phone.
                        }
                    }
                    if (limit.minutes > 0) notifyLimitReached(context, limit.name)
                }
            }
            limitBlocked = blocked
            limitBlockedUids = blockedUids
            AppBlocker.blocked = blockedApps
        }

        /** Once per app per day. */
        private fun notifyLimitReached(context: Context, name: String) {
            val day = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US)
                .format(java.util.Date())
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val key = "notified_$name"
            if (prefs.getString(key, null) == day) return
            prefs.edit().putString(key, day).apply()

            val nm = context.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(
                NotificationChannel(LIMIT_CHANNEL_ID, "Time limits", NotificationManager.IMPORTANCE_DEFAULT)
            )
            nm.notify(
                name.hashCode(),
                Notification.Builder(context, LIMIT_CHANNEL_ID)
                    .setContentTitle("$name time is up for today")
                    .setContentText("$name is blocked until midnight.")
                    .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                    .setAutoCancel(true)
                    .build()
            )
        }

        private fun loadConfig(context: Context) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            blocklist = prefs.getStringSet("blocklist", emptySet())?.toSet() ?: emptySet()
            bedtimeStartMin = prefs.getInt("bedtimeStart", -1)
            bedtimeEndMin = prefs.getInt("bedtimeEnd", -1)
            limits = parseLimits(prefs.getString("limits", "[]") ?: "[]")
        }

        fun inBedtime(): Boolean {
            val start = bedtimeStartMin
            val end = bedtimeEndMin
            if (start < 0 || end < 0 || start == end) return false
            val c = java.util.Calendar.getInstance()
            val now = c.get(java.util.Calendar.HOUR_OF_DAY) * 60 + c.get(java.util.Calendar.MINUTE)
            return if (start > end) now >= start || now < end else now in start until end
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        if (intent?.action == "STOP") {
            // While protected the filter stays up (with no rules it lets everything through).
            if (DeviceGuard.isDeviceOwner(this)) return START_STICKY
            stopVpn()
            return START_NOT_STICKY
        }
        // Both the app and always-on VPN can start us; never open a second interface.
        if (running) return START_STICKY
        startVpn()
        return START_STICKY
    }

    private fun startVpn() {
        loadConfig(this)
        createNotificationChannel()
        startForeground(NOTIFICATION_ID, buildNotification())

        val builder = Builder()
            .setSession("Family Screen Guard")
            .addAddress(VPN_ADDRESS, 32)
            .addDnsServer(FAKE_DNS_IP)
            .addRoute(FAKE_DNS_IP, 32)
            .setMtu(1500)
            .setBlocking(false)
        // Keep this app off the VPN so the parent can always reach it to turn the filter off.
        try {
            builder.addDisallowedApplication(packageName)
        } catch (e: Exception) {
            Log.w(TAG, "Could not exclude own app: ${e.message}")
        }

        vpnInterface = builder.establish() ?: run {
            Log.e(TAG, "Failed to establish VPN interface")
            stopSelf()
            return
        }

        running = true
        isRunning = true

        workerThread = Thread({ runPacketLoop() }, "DnsVpnWorker").also { it.start() }

        // Check-ins let the parent notice if the phone stops reporting (app removed,
        // filter switched off, phone off).
        heartbeat = java.util.concurrent.Executors.newSingleThreadScheduledExecutor().also {
            it.scheduleWithFixedDelay(
                {
                    DeviceStatus.heartbeat(this)
                    UsageHistory.report(this)
                }, 0, 15, java.util.concurrent.TimeUnit.MINUTES
            )
            // Daily time limits are re-checked every minute, and the parent's usage view
            // is updated whenever the numbers changed.
            it.scheduleWithFixedDelay(
                {
                    checkLimits(this)
                    UsageHistory.reportIfChanged(this)
                }, 1, 1, java.util.concurrent.TimeUnit.MINUTES
            )
            // Over-limit apps get the "time's up" screen within a few seconds of opening.
            it.scheduleWithFixedDelay(
                { AppBlocker.check(this) }, 5, 3, java.util.concurrent.TimeUnit.SECONDS
            )
        }
        Log.i(TAG, "VPN started, DNS filter active")
    }

    private fun runPacketLoop() {
        val fd = vpnInterface?.fileDescriptor ?: return
        val input = FileInputStream(fd)
        val output = FileOutputStream(fd)
        val buffer = ByteArray(32767)

        try {
            while (running) {
                val length = try {
                    input.read(buffer)
                } catch (e: Exception) {
                    if (running) Log.e(TAG, "Read error: ${e.message}")
                    break
                }
                if (length <= 0) {
                    // Non-blocking fd: avoid a busy loop when idle.
                    try { Thread.sleep(10) } catch (e: InterruptedException) { break }
                    continue
                }

                val packet = buffer.copyOf(length)
                // Forward lookups in parallel so one slow query doesn't stall the rest.
                executor.execute {
                    try {
                        val response = handlePacket(packet) ?: return@execute
                        synchronized(output) { output.write(response) }
                    } catch (e: Exception) {
                        Log.e(TAG, "Packet error: ${e.message}")
                    }
                }
            }
        } finally {
            // Fail open: if the loop dies while the VPN is up, every lookup would hang
            // and the whole phone would look offline. Tear the VPN down instead.
            if (running) {
                Log.e(TAG, "Packet loop stopped unexpectedly; shutting VPN down")
                stopVpn()
            }
        }
    }

    private val executor = java.util.concurrent.Executors.newFixedThreadPool(4)

    private fun handlePacket(packet: ByteArray): ByteArray? {
        if (packet.size < 20) return null
        val protocol = packet[9].toInt() and 0xFF
        if (protocol != 17) return null // UDP only

        val ipHeaderLen = (packet[0].toInt() and 0x0F) * 4
        if (packet.size < ipHeaderLen + 8) return null

        val dstPort = ((packet[ipHeaderLen + 2].toInt() and 0xFF) shl 8) or
                (packet[ipHeaderLen + 3].toInt() and 0xFF)
        if (dstPort != DNS_PORT) return null

        val srcPort = ((packet[ipHeaderLen].toInt() and 0xFF) shl 8) or
                (packet[ipHeaderLen + 1].toInt() and 0xFF)

        val dnsOffset = ipHeaderLen + 8
        val dnsPayload = packet.copyOfRange(dnsOffset, packet.size)

        val domain = parseDnsQuery(dnsPayload) ?: return null
        Log.d(TAG, "DNS query: $domain")

        return if (isBlocked(domain) || fromBlockedApp(packet, srcPort)) {
            Log.i(TAG, "Blocked: $domain")
            buildResponse(packet, dnsPayload, srcPort, ipHeaderLen, nxdomain = true)
        } else {
            forwardDnsQuery(packet, dnsPayload, srcPort, ipHeaderLen)
        }
    }

    /**
     * Whether the app that sent this lookup has used up its time limit. Android's resolver
     * tags each query with the requesting app's uid, which the VPN app can look up
     * (Android 10+). Older phones only get the domain-based blocking of presets.
     */
    private fun fromBlockedApp(packet: ByteArray, srcPort: Int): Boolean {
        val uids = limitBlockedUids
        if (uids.isEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        return try {
            val src = InetAddress.getByAddress(packet.copyOfRange(12, 16))
            val dst = InetAddress.getByAddress(packet.copyOfRange(16, 20))
            val uid = getSystemService(ConnectivityManager::class.java).getConnectionOwnerUid(
                OsConstants.IPPROTO_UDP,
                InetSocketAddress(src, srcPort),
                InetSocketAddress(dst, DNS_PORT),
            )
            uid in uids
        } catch (e: Exception) {
            false
        }
    }

    private fun parseDnsQuery(dns: ByteArray): String? {
        if (dns.size < 13) return null
        var pos = 12
        val parts = mutableListOf<String>()

        while (pos < dns.size) {
            val len = dns[pos].toInt() and 0xFF
            if (len == 0) break
            if ((len and 0xC0) == 0xC0) return null // compression pointer — skip
            pos++
            if (pos + len > dns.size) return null
            parts.add(String(dns, pos, len, Charsets.UTF_8))
            pos += len
        }

        return if (parts.isEmpty()) null else parts.joinToString(".")
    }

    private fun isBlocked(domain: String): Boolean {
        val lower = domain.lowercase().trimEnd('.')
        if (inBedtime()) return true
        fun matches(set: Set<String>) = set.any { blocked ->
            lower == blocked || lower.endsWith(".$blocked")
        }
        return matches(DNS_BYPASS) || matches(blocklist) || matches(limitBlocked)
    }

    private fun forwardDnsQuery(
        originalPacket: ByteArray,
        dnsQuery: ByteArray,
        clientPort: Int,
        ipHeaderLen: Int
    ): ByteArray? {
        for (server in UPSTREAM_DNS) {
            try {
                DatagramSocket().use { socket ->
                    protect(socket)
                    socket.soTimeout = 2000
                    socket.send(
                        DatagramPacket(dnsQuery, dnsQuery.size, InetAddress.getByName(server), DNS_PORT)
                    )
                    val respBuffer = ByteArray(4096)
                    val recvPacket = DatagramPacket(respBuffer, respBuffer.size)
                    socket.receive(recvPacket)
                    val dnsResponse = cacheSafe(respBuffer.copyOf(recvPacket.length))
                    return buildResponse(originalPacket, dnsResponse, clientPort, ipHeaderLen, nxdomain = false)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Forward to $server failed: ${e.message}")
            }
        }
        return null
    }

    /**
     * While an app is cut off, answers aren't cached at all, so the blocked app can't reuse
     * another app's lookup; while limits are only counting, they're cached briefly so a
     * block takes effect within a minute.
     */
    private fun cacheSafe(dns: ByteArray): ByteArray = when {
        limitBlockedUids.isNotEmpty() -> DnsTtl.clamp(dns, 0)
        limits.isNotEmpty() -> DnsTtl.clamp(dns, 60)
        else -> dns
    }

    private fun buildResponse(
        originalPacket: ByteArray,
        dnsPayload: ByteArray,
        clientPort: Int,
        ipHeaderLen: Int,
        nxdomain: Boolean
    ): ByteArray {
        val dns = if (nxdomain) {
            dnsPayload.copyOf().also { r ->
                r[2] = 0x81.toByte() // QR=1 response, RD=1
                r[3] = 0x83.toByte() // RA=1, RCODE=3 NXDOMAIN
                r[6] = 0; r[7] = 0  // 0 answers
            }
        } else dnsPayload

        val totalLen = ipHeaderLen + 8 + dns.size
        val resp = ByteArray(totalLen)

        // IP header: swap src/dst
        originalPacket.copyInto(resp, 0, 0, ipHeaderLen)
        resp[2] = (totalLen shr 8).toByte()
        resp[3] = (totalLen and 0xFF).toByte()
        originalPacket.copyInto(resp, 12, 16, 20) // dst IP → src
        originalPacket.copyInto(resp, 16, 12, 16) // src IP → dst
        resp[10] = 0; resp[11] = 0
        val checksum = ipChecksum(resp, ipHeaderLen)
        resp[10] = (checksum shr 8).toByte()
        resp[11] = (checksum and 0xFF).toByte()

        // UDP header
        resp[ipHeaderLen] = (53 shr 8).toByte()
        resp[ipHeaderLen + 1] = (53 and 0xFF).toByte()
        resp[ipHeaderLen + 2] = (clientPort shr 8).toByte()
        resp[ipHeaderLen + 3] = (clientPort and 0xFF).toByte()
        val udpLen = 8 + dns.size
        resp[ipHeaderLen + 4] = (udpLen shr 8).toByte()
        resp[ipHeaderLen + 5] = (udpLen and 0xFF).toByte()
        resp[ipHeaderLen + 6] = 0; resp[ipHeaderLen + 7] = 0

        dns.copyInto(resp, ipHeaderLen + 8)
        return resp
    }

    private fun ipChecksum(buf: ByteArray, len: Int): Int {
        var sum = 0L
        var i = 0
        while (i + 1 < len) {
            sum += (((buf[i].toInt() and 0xFF) shl 8) or (buf[i + 1].toInt() and 0xFF)).toLong()
            i += 2
        }
        while (sum shr 16 != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
        return sum.inv().toInt() and 0xFFFF
    }

    /** The child disconnected the VPN in Settings (or another VPN app took over). */
    override fun onRevoke() {
        Thread { DeviceStatus.report(this, mapOf("tamperReason" to "vpn_off"), tamper = true) }.start()
        super.onRevoke()
    }

    private fun stopVpn() {
        heartbeat?.shutdownNow()
        heartbeat = null
        running = false
        isRunning = false
        workerThread?.interrupt()
        vpnInterface?.close()
        vpnInterface = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        stopVpn()
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "DNS Filter",
            NotificationManager.IMPORTANCE_LOW
        ).apply { description = "Family Screen Guard is active" }
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val builder = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Family Screen Guard")
            .setContentText("DNS filter active")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
        if (!DeviceGuard.isDeviceOwner(this)) {
            val stopIntent = PendingIntent.getService(
                this, 0,
                Intent(this, DnsVpnService::class.java).apply { action = "STOP" },
                PendingIntent.FLAG_IMMUTABLE
            )
            builder.addAction(Notification.Action.Builder(null, "Stop", stopIntent).build())
        }
        return builder.build()
    }
}
