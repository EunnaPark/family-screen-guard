package com.guardapp.family_screen_guard

import com.guardapp.family_screen_guard.UsageReader.DEVICE_SHUTDOWN
import com.guardapp.family_screen_guard.UsageReader.MOVE_TO_BACKGROUND
import com.guardapp.family_screen_guard.UsageReader.MOVE_TO_FOREGROUND
import com.guardapp.family_screen_guard.UsageReader.SCREEN_OFF
import org.junit.Assert.assertEquals
import org.junit.Test

class UsageCountTest {
    private val min = 60_000L
    private val yt = "com.google.android.youtube"
    private val chat = "com.kakao.talk"

    private fun total(vararg ev: Triple<Int, String, Long>, end: Long = 24 * 60 * min) =
        UsageReader.foregroundTotals(ev.toList(), end)

    @Test fun normalOpenAndClose() {
        assertEquals(10 * min, total(Triple(MOVE_TO_FOREGROUND, yt, 0), Triple(MOVE_TO_BACKGROUND, yt, 10 * min))[yt])
    }

    @Test fun screenOffEndsAppWithNoCloseEvent() {
        // Watched 5 minutes, screen went off, nothing else all day: 5 minutes, not until midnight.
        assertEquals(5 * min, total(Triple(MOVE_TO_FOREGROUND, yt, 0), Triple(SCREEN_OFF, "android", 5 * min))[yt])
    }

    @Test fun shutdownEndsAppWithNoCloseEvent() {
        assertEquals(3 * min, total(Triple(MOVE_TO_FOREGROUND, yt, 0), Triple(DEVICE_SHUTDOWN, "android", 3 * min))[yt])
    }

    @Test fun openingAnotherAppEndsThePreviousOne() {
        val t = total(
            Triple(MOVE_TO_FOREGROUND, yt, 0),
            Triple(MOVE_TO_FOREGROUND, chat, 4 * min),
            Triple(MOVE_TO_BACKGROUND, chat, 6 * min),
        )
        assertEquals(4 * min, t[yt])
        assertEquals(2 * min, t[chat])
    }

    @Test fun appStillOnScreenCountsToEnd() {
        assertEquals(7 * min, total(Triple(MOVE_TO_FOREGROUND, yt, 0), end = 7 * min)[yt])
    }
}
