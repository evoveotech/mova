package com.mova.ui

import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DailyTrendWindowTest {
    private val today = LocalDate.of(2026, 1, 3)

    private fun point(daysAgo: Long, value: Double = 42.0) =
        DailyTrendPoint(today.minusDays(daysAgo), value, "fixture")

    @Test
    fun trailingRangesAreInclusiveAndExcludeFutureAndNonFiniteObservations() {
        for (days in listOf(7, 30, 90, 180, 365)) {
            val first = point(days - 1L)
            val last = point(0, 0.0)
            val window = dailyTrendWindow(
                listOf(point(-1), last, point(2, Double.NaN), point(days.toLong()), first), today, days,
            )
            assertEquals(listOf(first, last), window.points)
            assertEquals(days.toLong(), window.dayCount)
            assertEquals(0.5f / days, window.fraction(first.day), 0.00001f)
            assertEquals(1f - 0.5f / days, window.fraction(last.day), 0.00001f)
        }
    }

    @Test
    fun onlyAdjacentCalendarReadingsShareASegment() {
        val window = dailyTrendWindow(listOf(point(8), point(7), point(5), point(2), point(1)), today, 30)
        assertEquals(listOf(0..1, 2..2, 3..4), window.segments)
        assertEquals(2f / 30f, window.fraction(window.points[2].day) - window.fraction(window.points[1].day), 0.00001f)
    }

    @Test
    fun singletonKeepsItsOwnDateAndEmptyRangeDoesNotWiden() {
        val singleton = point(4, 0.0)
        val window = dailyTrendWindow(listOf(singleton), today, 7)
        assertEquals(listOf(singleton), window.points)
        assertEquals(listOf(0..0), window.segments)
        assertEquals(2.5f / 7f, window.fraction(singleton.day), 0.00001f)
        val empty = dailyTrendWindow(listOf(point(7)), today, 7)
        assertTrue(empty.points.isEmpty())
        assertTrue(empty.segments.isEmpty())
        assertEquals(today.minusDays(6), empty.start)
        assertEquals(today, empty.end)
    }

    @Test
    fun allHistoryIncludesOldPointsAndUsesTodaysUpperBound() {
        val first = point(1100)
        val window = dailyTrendWindow(listOf(point(-1), point(20), first), today, null)
        assertEquals(first.day, window.start)
        assertEquals(today, window.end)
        assertEquals(listOf(first, point(20)), window.points)
    }
}
