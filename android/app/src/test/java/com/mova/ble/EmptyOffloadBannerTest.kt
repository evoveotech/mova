package com.mova.ble

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #1754: the empty-offload banner reflects the ACTUAL state and never blames the clock when this
 * connect's GET_CLOCK answered with a set clock. Mirrors the Swift `EmptyOffloadBannerTests`.
 */
class EmptyOffloadBannerTest {
    private val now = 1_797_237_000L
    private fun banner(clock: Boolean, noCursor: Boolean, stale: Long?) =
        Backfiller.emptyOffloadBanner(
            clockCorrelated = clock,
            noFlashCursor = noCursor,
            staleNewest = stale,
            wallNowUnix = now,
        )

    @Test fun clockIsNeverBlamedWhenCorrelated() {
        for (noCursor in listOf(false, true)) {
            for (stale in listOf(null, now - 10 * 86_400L)) {
                val b = banner(true, noCursor, stale)
                assertFalse(b, b.contains("lost sync"))
                assertFalse(b, b.contains("re-sets its clock"))
                if (noCursor || stale != null) assertTrue(b, b.contains("Clock is fine (checked just now)"))
            }
        }
    }

    @Test fun eachStateNamesANextAction() {
        for (clock in listOf(false, true)) {
            for (noCursor in listOf(false, true)) {
                for (stale in listOf(null, now - 5 * 86_400L)) {
                    val b = banner(clock, noCursor, stale)
                    assertTrue(
                        b,
                        listOf("charge", "share a strap log", "sync again", "restart strap")
                            .any { b.lowercase().contains(it) },
                    )
                }
            }
        }
    }

    @Test fun uncorrelatedKeepsTheClockAdvice() {
        assertEquals(banner(false, true, null), Backfiller.noFlashCursorBanner)
        assertEquals(
            banner(false, false, now - 3 * 86_400L),
            Backfiller.staleRecordBanner(now - 3 * 86_400L, now),
        )
        assertEquals(banner(false, false, null), Backfiller.noSensorRecordsBanner)
        assertEquals("advancing cursor: sensor, not clock", Backfiller.noSensorRecordsBanner, banner(true, false, null))
        assertTrue(banner(true, false, now - 10 * 86_400L).contains("10 day(s) old"))
    }

    @Test fun onlyAPlausibleReplyCountsAsClockSet() {
        assertTrue(Backfiller.clockReplyIsSet(now, now))
        assertTrue(Backfiller.clockReplyIsSet(now - 86_400L, now))
        assertFalse(Backfiller.clockReplyIsSet(31_553_056L, now))
    }
}
