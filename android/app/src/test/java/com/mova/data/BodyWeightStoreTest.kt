package com.mova.data

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Cross-platform storage-contract tests for `bodyWeightEntry` + its `mova-weight` `metricSeries`
 * projection (spec 031) — the Kotlin mirror of Swift's `BodyWeightStoreTests`.
 *
 * No Robolectric in this environment, so the DAO's `@Transaction` default methods are exercised
 * against a hand-written in-memory implementation: the query *primitives* are faked, the
 * transaction *logic* (upsert → reproject latest-per-day, delete → reproject, replace →
 * reproject-both-days) is the real code under test.
 */
class BodyWeightStoreTest {

    /** In-memory `BodyWeightDao`: every @Query primitive faked; the @Transaction defaults are
     *  inherited from the interface, so the reprojection sequences being tested are the
     *  production ones. */
    private class FakeDao : BodyWeightDao {
        val rows = LinkedHashMap<String, BodyWeightEntry>()
        val series = LinkedHashMap<Triple<String, String, String>, MetricSeriesRow>()

        override suspend fun insertBodyWeightsRaw(rows: List<BodyWeightEntry>) {
            for (r in rows) {
                // REPLACE semantics on BOTH keys: the id PK, and the (deviceId, takenAt, source)
                // natural UNIQUE index — a re-log under a fresh id updates, never duplicates.
                val natural = Triple(r.deviceId, r.takenAt, r.source)
                this.rows.values.find {
                    Triple(it.deviceId, it.takenAt, it.source) == natural
                }?.let { this.rows.remove(it.id) }
                this.rows[r.id] = r
            }
        }

        override suspend fun bodyWeights(deviceId: String) =
            rows.values.filter { it.deviceId == deviceId }.sortedBy { it.takenAt }

        override suspend fun bodyWeightsInRange(deviceId: String, from: String, to: String) =
            rows.values.filter { it.deviceId == deviceId && it.day in from..to }
                .sortedBy { it.takenAt }

        override suspend fun bodyWeightById(id: String) = rows[id]

        override suspend fun latestForDay(deviceId: String, day: String) =
            rows.values.filter { it.deviceId == deviceId && it.day == day }
                .maxByOrNull { it.takenAt }?.weightKg

        override suspend fun deleteBodyWeightRaw(id: String) { rows.remove(id) }

        override suspend fun upsertMetricSeries(rows: List<MetricSeriesRow>) {
            rows.forEach { series[Triple(it.deviceId, it.day, it.key)] = it }
        }

        override suspend fun deleteMetricSeriesPoint(deviceId: String, day: String, key: String) {
            series.remove(Triple(deviceId, day, key))
        }

        override suspend fun metricSeries(deviceId: String, key: String, from: String, to: String) =
            series.values.filter { it.deviceId == deviceId && it.key == key && it.day in from..to }
                .sortedBy { it.day }
    }

    private fun mk(
        id: String, day: String, takenAt: Long, kg: Double,
        source: String = "manual", note: String? = null, waterMark: String? = null,
        deviceId: String = "my-whoop",
    ) = BodyWeightEntry(id, deviceId, day, takenAt, kg, source, note, waterMark)

    private fun FakeDao.projected() =
        series.values.filter { it.deviceId == BodyWeightDao.MOVA_WEIGHT_SOURCE_ID }
            .sortedBy { it.day }.map { it.day to it.value }

    @Test
    fun upsertAndReads() = runBlocking {
        val dao = FakeDao()
        dao.upsertBodyWeights(listOf(
            mk("a", "2026-01-10", 1_736_500_000, 82.4),
            mk("b", "2026-03-10", 1_741_600_000, 81.1),
            mk("c", "2026-02-10", 1_739_000_000, 81.8),
        ))

        assertEquals(listOf(1_736_500_000L, 1_739_000_000L, 1_741_600_000L),
                     dao.bodyWeights("my-whoop").map { it.takenAt })
        assertEquals(listOf("c"), dao.bodyWeightsInRange("my-whoop", "2026-02-01", "2026-03-01").map { it.id })
        assertEquals("b", dao.bodyWeights("my-whoop").maxByOrNull { it.takenAt }?.id)
    }

    @Test
    fun upsertIdempotentByNaturalKey() = runBlocking {
        val dao = FakeDao()
        dao.upsertBodyWeights(listOf(mk("a", "2026-01-10", 1_736_500_000, 82.4)))
        // Same (deviceId, takenAt, source), fresh id + new value → UPDATE, not insert.
        dao.upsertBodyWeights(listOf(mk("different-id", "2026-01-10", 1_736_500_000, 81.9)))

        val all = dao.bodyWeights("my-whoop")
        assertEquals(1, all.size)
        assertEquals(81.9, all[0].weightKg, 0.0)
    }

    @Test
    fun writeProjectsLatestPerDayToMetricSeries() = runBlocking {
        val dao = FakeDao()
        dao.upsertBodyWeights(listOf(
            mk("a", "2026-01-10", 1_736_500_000, 82.4),
            mk("b", "2026-01-10", 1_736_590_000, 83.0),
            mk("c", "2026-03-10", 1_741_600_000, 81.0),
        ))

        assertEquals(listOf("2026-01-10" to 83.0, "2026-03-10" to 81.0), dao.projected())
    }

    @Test
    fun deleteReprojectsDay() = runBlocking {
        val dao = FakeDao()
        dao.upsertBodyWeights(listOf(
            mk("a", "2026-01-10", 1_736_500_000, 82.4),
            mk("b", "2026-01-10", 1_736_590_000, 83.0),
        ))

        assertTrue(dao.deleteBodyWeight("b"))
        assertEquals(listOf("2026-01-10" to 82.4), dao.projected())

        assertTrue(dao.deleteBodyWeight("a"))
        assertTrue("a removed last weigh-in leaves no stale projection", dao.projected().isEmpty())
        assertFalse(dao.deleteBodyWeight("a"))
    }

    @Test
    fun replaceMovesDayAndReprojectsBoth() = runBlocking {
        val dao = FakeDao()
        dao.upsertBodyWeights(listOf(
            mk("a", "2026-01-10", 1_736_500_000, 82.4),
            mk("b", "2026-01-12", 1_736_700_000, 82.0),
        ))

        val old = dao.replaceBodyWeight("a", mk("a", "2026-01-11", 1_736_600_000, 82.2))
        assertEquals("2026-01-10", old?.day)
        assertEquals(listOf("2026-01-11" to 82.2, "2026-01-12" to 82.0), dao.projected())
    }

    @Test
    fun replaceUnknownIdWritesNothing() = runBlocking {
        val dao = FakeDao()
        val old = dao.replaceBodyWeight("ghost", mk("g", "2026-01-10", 1_736_500_000, 82.4))
        assertNull(old)
        assertTrue(dao.bodyWeights("my-whoop").isEmpty())
        assertTrue(dao.projected().isEmpty())
    }

    @Test
    fun waterMarkAndNoteRoundTrip() = runBlocking {
        val dao = FakeDao()
        dao.upsertBodyWeights(listOf(
            mk("a", "2026-01-10", 1_736_500_000, 82.4, note = "post-holiday",
               waterMark = "saltyOrParty"),
        ))
        val row = dao.bodyWeights("my-whoop").first()
        assertEquals("post-holiday", row.note)
        assertEquals("saltyOrParty", row.waterMark)
    }

    // -- BodyWeightStore facade (the Kotlin analogue of RepositoryWeight.swift) -------------

    private val utc = java.time.ZoneId.of("UTC")

    private fun store(dao: FakeDao, nowIso: String) = BodyWeightStore(
        dao,
        zoneId = { utc },
        now = { java.time.Instant.parse(nowIso) },
    )

    @Test
    fun logWeightWritesRowAndProjection() = runBlocking {
        val dao = FakeDao()
        val s = store(dao, "2026-03-05T08:00:00Z")
        val row = s.logWeight(82.4, at = java.time.Instant.parse("2026-03-05T08:00:00Z"))!!

        assertEquals("mova-weight", row.deviceId)
        assertEquals("2026-03-05", row.day)
        assertEquals("manual", row.source)
        assertEquals(listOf("2026-03-05" to 82.4), dao.projected())
        assertNull("non-positive weights are rejected", s.logWeight(0.0))
        assertNull(s.logWeight(-3.0))
    }

    @Test
    fun updateWeightMovesDay() = runBlocking {
        val dao = FakeDao()
        val s = store(dao, "2026-03-05T08:00:00Z")
        val row = s.logWeight(82.4, at = java.time.Instant.parse("2026-03-05T08:00:00Z"))!!
        // Move the same entry a day later — both days re-project.
        assertTrue(s.updateWeight(row.id, 82.9,
                                  java.time.Instant.parse("2026-03-06T08:00:00Z"), null))
        assertEquals(listOf("2026-03-06" to 82.9), dao.projected())
        assertFalse(s.updateWeight("ghost", 80.0, java.time.Instant.now(), null))
        assertFalse(s.updateWeight(row.id, 0.0, java.time.Instant.now(), null))
    }

    @Test
    fun deleteWeightRejectsImportedAndUnknownIds() = runBlocking {
        val dao = FakeDao()
        val s = store(dao, "2026-03-05T08:00:00Z")
        assertFalse(s.deleteWeight("not-mine"))
        val row = s.logWeight(82.4)!!
        assertTrue(s.deleteWeight(row.id))
        assertTrue(dao.projected().isEmpty())
    }

    @Test
    fun weightSeriesUnionsImportedTiersManualWins() = runBlocking {
        val dao = FakeDao()
        // Imported cells under the two health-store sources.
        dao.upsertMetricSeries(listOf(
            MetricSeriesRow("apple-health", "2026-03-01", "weight", 80.0),
            MetricSeriesRow("health-connect", "2026-03-02", "weight", 80.5),
            MetricSeriesRow("apple-health", "2026-03-03", "weight", 80.9),
        ))
        val s = store(dao, "2026-03-05T08:00:00Z")
        s.logWeight(81.2, at = java.time.Instant.parse("2026-03-03T09:00:00Z"))

        val series = s.weightSeries("2026-03-01", "2026-03-05")
        assertEquals(listOf(80.0, 80.5, 81.2), series.map { it.value })
        assertEquals("manual wins the shared day",
                     com.mova.analytics.WeightSeries.WeightSource.MANUAL, series[2].source)
    }
}
