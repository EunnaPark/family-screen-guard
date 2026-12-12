package com.guardapp.family_screen_guard

/**
 * Android caches DNS answers for all apps together, so an app that's blocked by uid could
 * still get an address another app looked up. Shortening the TTLs in our answers keeps
 * that cache from outliving a block.
 */
object DnsTtl {
    private const val TYPE_OPT = 41 // EDNS: its "TTL" field holds flags, not a lifetime

    /** A copy of [dns] with every record's TTL capped at [maxSeconds]; [dns] itself if unparsable. */
    fun clamp(dns: ByteArray, maxSeconds: Int): ByteArray {
        if (dns.size < 12) return dns
        val out = dns.copyOf()
        fun u16(i: Int) = ((out[i].toInt() and 0xFF) shl 8) or (out[i + 1].toInt() and 0xFF)
        fun skipName(start: Int): Int {
            var i = start
            while (true) {
                if (i >= out.size) return -1
                val len = out[i].toInt() and 0xFF
                when {
                    len == 0 -> return i + 1
                    (len and 0xC0) == 0xC0 -> return if (i + 2 <= out.size) i + 2 else -1
                    (len and 0xC0) != 0 -> return -1
                    else -> i += 1 + len
                }
            }
        }
        val questions = u16(4)
        val records = u16(6) + u16(8) + u16(10)
        var pos = 12
        repeat(questions) {
            pos = skipName(pos)
            if (pos < 0 || pos + 4 > out.size) return dns
            pos += 4
        }
        repeat(records) {
            pos = skipName(pos)
            if (pos < 0 || pos + 10 > out.size) return dns
            val type = u16(pos)
            val ttlAt = pos + 4
            if (type != TYPE_OPT) {
                val ttl = ((out[ttlAt].toLong() and 0xFF) shl 24) or
                    ((out[ttlAt + 1].toLong() and 0xFF) shl 16) or
                    ((out[ttlAt + 2].toLong() and 0xFF) shl 8) or
                    (out[ttlAt + 3].toLong() and 0xFF)
                if (ttl > maxSeconds) {
                    out[ttlAt] = (maxSeconds ushr 24).toByte()
                    out[ttlAt + 1] = (maxSeconds ushr 16).toByte()
                    out[ttlAt + 2] = (maxSeconds ushr 8).toByte()
                    out[ttlAt + 3] = maxSeconds.toByte()
                }
            }
            val rdLength = u16(pos + 8)
            pos += 10 + rdLength
            if (pos > out.size) return dns
        }
        return out
    }
}
