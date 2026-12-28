package com.mova.analytics

import com.mova.analytics.ScheduledPlan.Session
import com.mova.analytics.ScheduledPlan.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Kotlin twin of `PlanScheduleTests.swift`. The oracle literal in [matchesSwiftOracle] is the
 * verbatim stdout of the Swift `Plans` twin compiled standalone
 * (`swiftc -O PlanSchedule.swift main.swift`) — the parity contract's proof that both platforms
 * reconcile identically.
 */
class ScheduledPlanTest {

    private fun session(
        id: String, day: String, planId: String? = "p1",
        status: Status = Status.PLANNED, movedFrom: String? = null, createdAt: Long = 1000,
    ) = Session(id, planId, "prog-$id", day, "T$id", status, movedFrom, createdAt, createdAt)

    @Test
    fun dayKeyResolvesInTheGivenZone() {
        val ts = 1_797_377_400L // 2026-12-15T23:30:00Z
        assertEquals("2026-12-16", ScheduledPlan.dayKey(ts, "Europe/Berlin"))
        assertEquals("2026-12-15", ScheduledPlan.dayKey(ts, "UTC"))
        assertEquals("2026-12-15", ScheduledPlan.dayKey(ts, "Nowhere/Ville"))
    }

    @Test
    fun moveKeepsTheFirstPlannedDay() {
        val first = ScheduledPlan.moved(session("a", "2026-12-08"), "2026-12-09", 2000)
        assertEquals("2026-12-09", first.day)
        assertEquals(Status.MOVED, first.status)
        assertEquals("2026-12-08", first.movedFrom)
        val second = ScheduledPlan.moved(first, "2026-12-11", 3000)
        assertEquals("2026-12-11", second.day)
        assertEquals("2026-12-08", second.movedFrom)
    }

    @Test
    fun resumeClearsMovedFromAndReopens() {
        val moved = ScheduledPlan.moved(session("a", "2026-12-08"), "2026-12-09", 2000)
        val skipped = ScheduledPlan.skipped(moved, 3000)
        val resumed = ScheduledPlan.resumed(skipped, 4000)
        assertEquals(Status.PLANNED, resumed.status)
        assertNull(resumed.movedFrom)
        assertEquals("2026-12-09", resumed.day)
        assertEquals(4000, resumed.updatedAt)
    }

    @Test
    fun reconcileConsumesOnceAndNeverAutoCompletesTerminals() {
        val resolved = ScheduledPlan.reconcile(
            listOf(
                session("a", "2026-12-16", createdAt = 1000),
                session("b", "2026-12-16", createdAt = 2000),
                session("c", "2026-12-16", status = Status.SKIPPED, createdAt = 3000),
            ),
            workoutDayKeys = listOf("2026-12-16", "2026-12-16"),
            today = "2026-12-16",
        )
        assertEquals(Status.DONE, resolved.first { it.session.id == "a" }.effectiveStatus)
        assertEquals(Status.DONE, resolved.first { it.session.id == "b" }.effectiveStatus)
        assertEquals(Status.SKIPPED, resolved.first { it.session.id == "c" }.effectiveStatus)
    }

    @Test
    fun matchesSwiftOracle() {
        val out = StringBuilder()

        fun dump(resolved: List<ScheduledPlan.Resolved>) {
            for (x in resolved) {
                out.append("${x.session.id}|${x.session.day}|${x.session.status.token}|")
                    .append("${x.effectiveStatus.token}|${x.isOverdue}|${x.session.movedFrom ?: "-"}\n")
            }
        }

        // Case A: same-day complete + open future + stored done + skipped
        dump(ScheduledPlan.reconcile(
            listOf(
                session("a", "2026-12-16", createdAt = 1000),
                session("b", "2026-12-17", createdAt = 2000),
                session("c", "2026-12-15", status = Status.SKIPPED, createdAt = 3000),
                session("d", "2026-12-16", planId = null, status = Status.DONE, createdAt = 4000),
            ),
            workoutDayKeys = listOf("2026-12-16", "2026-12-15"), today = "2026-12-17"))

        out.append("--B\n")
        // Case B: consume-once ordering — 2 open same day, 1 workout → earliest createdAt wins
        dump(ScheduledPlan.reconcile(
            listOf(
                session("z", "2026-12-16", createdAt = 5000),
                session("y", "2026-12-16", createdAt = 1000),
            ),
            workoutDayKeys = listOf("2026-12-16"), today = "2026-12-16"))

        out.append("--C\n")
        // Case C: overdue presentational + movedFrom chain
        val m1 = ScheduledPlan.moved(session("m", "2026-12-08", createdAt = 1000), "2026-12-09", 2000)
        val m2 = ScheduledPlan.moved(m1, "2026-12-11", 3000)
        dump(ScheduledPlan.reconcile(
            listOf(m2, session("n", "2026-12-20", createdAt = 1500)),
            workoutDayKeys = emptyList(), today = "2026-12-16"))

        out.append("--SUM\n")
        val res = ScheduledPlan.reconcile(
            listOf(
                session("a", "2026-12-15", planId = "p1", createdAt = 1),
                session("b", "2026-12-16", planId = "p1", createdAt = 2),
                session("c", "2026-12-18", planId = "p2", createdAt = 3),
                session("d", "2026-12-16", planId = null, createdAt = 4),
            ),
            workoutDayKeys = listOf("2026-12-15", "2026-12-16", "2026-12-18"), today = "2026-12-16")
        for ((k, v) in ScheduledPlan.planSummary(res).toSortedMap()) {
            out.append("$k:${v.done}/${v.total}\n")
        }

        out.append("--KEY\n")
        out.append(ScheduledPlan.dayKey(1_797_377_400L, "Europe/Berlin")).append('\n')
        out.append(ScheduledPlan.dayKey(1_797_377_400L, "UTC")).append('\n')

        // Verbatim stdout of the standalone-compiled Swift twin over the same fixtures.
        val expected = """
            a|2026-12-16|planned|done|false|-
            b|2026-12-17|planned|planned|false|-
            c|2026-12-15|skipped|skipped|false|-
            d|2026-12-16|done|done|false|-
            --B
            z|2026-12-16|planned|planned|false|-
            y|2026-12-16|planned|done|false|-
            --C
            m|2026-12-11|moved|moved|true|2026-12-08
            n|2026-12-20|planned|planned|false|-
            --SUM
            p1:2/2
            p2:1/1
            --KEY
            2026-12-16
            2026-12-15
        """.trimIndent() + "\n"
        assertEquals(expected, out.toString())
    }

    @Test
    fun overdueIsPresentationalOnly() {
        val resolved = ScheduledPlan.reconcile(
            listOf(
                session("a", "2026-12-10"),
                session("b", "2026-12-17"),
                session("c", "2026-12-10", status = Status.SKIPPED),
            ),
            workoutDayKeys = emptyList(), today = "2026-12-16")
        assertTrue(resolved[0].isOverdue)
        assertFalse(resolved[1].isOverdue)
        assertFalse(resolved[2].isOverdue)
        assertEquals(Status.PLANNED, resolved[0].session.status)
    }
}
