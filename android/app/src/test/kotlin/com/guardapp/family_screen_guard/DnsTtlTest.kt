package com.guardapp.family_screen_guard

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class DnsTtlTest {
    // Response for example.com A: one answer (name pointer, TTL 3600) + an EDNS OPT record.
    private fun response(): ByteArray {
        val b = mutableListOf<Int>()
        b += listOf(0x12, 0x34, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 1)
        b += listOf(7) + "example".map { it.code } + listOf(3) + "com".map { it.code } + listOf(0)
        b += listOf(0, 1, 0, 1) // A, IN
        b += listOf(0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0x0E, 0x10, 0, 4, 93, 184, 216, 34)
        b += listOf(0, 0, 41, 0x10, 0x00, 0, 0, 0x80, 0x00, 0, 0) // OPT, DO flag in TTL field
        return b.map { it.toByte() }.toByteArray()
    }

    private fun ttlAt(b: ByteArray, i: Int) =
        ((b[i].toInt() and 0xFF) shl 24) or ((b[i + 1].toInt() and 0xFF) shl 16) or
            ((b[i + 2].toInt() and 0xFF) shl 8) or (b[i + 3].toInt() and 0xFF)

    private val answerTtl = 12 + 13 + 4 + 6
    private val optTtl = answerTtl + 4 + 2 + 4 + 1 + 2 + 2 // rest of answer, then OPT name/type/class

    @Test fun capsAnswerTtl() {
        val out = DnsTtl.clamp(response(), 60)
        assertEquals(60, ttlAt(out, answerTtl))
    }

    @Test fun zeroDisablesCaching() {
        assertEquals(0, ttlAt(DnsTtl.clamp(response(), 0), answerTtl))
    }

    @Test fun leavesOptFlagsAlone() {
        val out = DnsTtl.clamp(response(), 0)
        assertEquals(0x8000, ttlAt(out, optTtl))
    }

    @Test fun keepsShorterTtl() {
        assertEquals(3600, ttlAt(DnsTtl.clamp(response(), 7200), answerTtl))
    }

    @Test fun truncatedPacketIsReturnedUnchanged() {
        val cut = response().copyOf(30)
        assertArrayEquals(cut, DnsTtl.clamp(cut, 0))
    }
}
