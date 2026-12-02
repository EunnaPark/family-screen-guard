package com.guardapp.family_screen_guard

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress

class DnsVpnService : VpnService() {

    private var vpnInterface: ParcelFileDescriptor? = null
    private var running = false
    private var workerThread: Thread? = null

    companion object {
        private const val TAG = "DnsVpnService"
        private const val CHANNEL_ID = "dns_vpn_channel"
        private const val NOTIFICATION_ID = 1
        private const val DNS_PORT = 53
        private const val FAKE_DNS_IP = "10.0.0.2"
        private const val VPN_ADDRESS = "10.0.0.1"
        private const val REAL_DNS = "8.8.8.8"

        @Volatile var isRunning = false
        @Volatile var blocklist: Set<String> = emptySet()
        // Minutes since midnight; -1 = bedtime off. Checked per lookup so bedtime
        // starts and ends on time even if the Flutter app is killed.
        @Volatile var bedtimeStartMin = -1
        @Volatile var bedtimeEndMin = -1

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
        if (intent?.action == "STOP") {
            stopVpn()
            return START_NOT_STICKY
        }
        startVpn()
        return START_STICKY
    }

    private fun startVpn() {
        createNotificationChannel()
        startForeground(NOTIFICATION_ID, buildNotification())

        val builder = Builder()
            .setSession("Family Screen Guard")
            .addAddress(VPN_ADDRESS, 24)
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
        Log.i(TAG, "VPN started, DNS filter active")
    }

    private fun runPacketLoop() {
        val fd = vpnInterface?.fileDescriptor ?: return
        val input = FileInputStream(fd)
        val output = FileOutputStream(fd)
        val buffer = ByteArray(32767)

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
                val response = handlePacket(packet) ?: return@execute
                try {
                    synchronized(output) { output.write(response) }
                } catch (e: Exception) {
                    Log.e(TAG, "Write error: ${e.message}")
                }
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

        return if (isBlocked(domain)) {
            Log.i(TAG, "Blocked: $domain")
            buildResponse(packet, dnsPayload, srcPort, ipHeaderLen, nxdomain = true)
        } else {
            forwardDnsQuery(packet, dnsPayload, srcPort, ipHeaderLen)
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
        return blocklist.any { blocked ->
            lower == blocked || lower.endsWith(".$blocked")
        }
    }

    private fun forwardDnsQuery(
        originalPacket: ByteArray,
        dnsQuery: ByteArray,
        clientPort: Int,
        ipHeaderLen: Int
    ): ByteArray? {
        return try {
            val socket = DatagramSocket()
            protect(socket)
            socket.soTimeout = 3000

            val sendPacket = DatagramPacket(
                dnsQuery, dnsQuery.size,
                InetAddress.getByName(REAL_DNS), DNS_PORT
            )
            socket.send(sendPacket)

            val respBuffer = ByteArray(4096)
            val recvPacket = DatagramPacket(respBuffer, respBuffer.size)
            socket.receive(recvPacket)
            socket.close()

            val dnsResponse = respBuffer.copyOf(recvPacket.length)
            buildResponse(originalPacket, dnsResponse, clientPort, ipHeaderLen, nxdomain = false)
        } catch (e: Exception) {
            Log.w(TAG, "Forward failed: ${e.message}")
            null
        }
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

    private fun stopVpn() {
        running = false
        isRunning = false
        workerThread?.interrupt()
        vpnInterface?.close()
        vpnInterface = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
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
        val stopIntent = PendingIntent.getService(
            this, 0,
            Intent(this, DnsVpnService::class.java).apply { action = "STOP" },
            PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Family Screen Guard")
            .setContentText("DNS filter active")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .addAction(Notification.Action.Builder(null, "Stop", stopIntent).build())
            .setOngoing(true)
            .build()
    }
}
