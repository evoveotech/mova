package com.mova.ingest

import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.metadata.DataOrigin
import androidx.health.connect.client.records.metadata.Metadata
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant

/**
 * Pins the Health Connect sleep import's dominant-source election and merged-night emission — the
 * twin of `AppleHealthAggregator.sleepSessions` on the Apple lane:
 *
 *  - Records whose spans chain with < [HealthConnectImporter.SLEEP_SESSION_GAP_S] gaps are ONE night
 *    (a nap and a night stay separate; an overnight bathroom gap merges).
 *  - Per cluster, only the data-origin covering the most ASLEEP stage-minutes keeps its records —
 *    a phone app and a watch staging the same night must not stack into two rows or double-count
 *    the day totals. Stage-less records stake no claim, like Apple's in-bed intervals.
 *  - `stagesJSON` carries the real `[{start,end,stage}]` timeline (the Oura/Xiaomi byte shape), and
 *    `efficiency` is asleep stage-seconds / merged span — never a fabricated 1.0.
 */
class HealthConnectSleepElectionTest {

    private fun record(
        source: String,
        startS: Long,
        endS: Long,
        vararg stages: Triple<Long, Long, Int>,
    ): SleepSessionRecord = SleepSessionRecord(
        startTime = Instant.ofEpochSecond(startS),
        startZoneOffset = null,
        endTime = Instant.ofEpochSecond(endS),
        endZoneOffset = null,
        stages = stages.map { (s, e, t) ->
            SleepSessionRecord.Stage(Instant.ofEpochSecond(s), Instant.ofEpochSecond(e), t)
        },
        metadata = Metadata(
            id = "",
            dataOrigin = DataOrigin(source),
            lastModifiedTime = Instant.EPOCH,
            clientRecordId = null,
            clientRecordVersion = 0,
            device = null,
            recordingMethod = 0,
        ),
    )

    private fun paired(
        source: String,
        startS: Long,
        endS: Long,
        vararg stages: Triple<Long, Long, Int>,
    ): Pair<String, SleepSessionRecord> = "2026-01-16" to record(source, startS, endS, *stages)

    // --- election ---------------------------------------------------------------------------------

    @Test fun twoSourcesStagingTheSameNightKeepOnlyTheRicherOne() {
        // Watch writes the staged night; a phone app writes a thin overlapping record for it.
        val watch = paired("com.vendor.watch", 22_000L, 30_000L,
            Triple(22_000L, 26_000L, SleepSessionRecord.STAGE_TYPE_LIGHT),
            Triple(26_000L, 30_000L, SleepSessionRecord.STAGE_TYPE_DEEP))
        val phone = paired("com.vendor.phone", 22_500L, 29_500L,
            Triple(22_500L, 29_500L, SleepSessionRecord.STAGE_TYPE_SLEEPING))

        val clusters = HealthConnectImporter.electDominantSleepSources(listOf(phone, watch))

        assertEquals(1, clusters.size)
        assertEquals(listOf(watch), clusters[0])
    }

    @Test fun awakeAndStageLessRecordsStakeNoClaim() {
        // A record with ONLY awake stages weighs 0 asleep minutes, as does a stage-less one — either
        // must lose to any record carrying real asleep stages.
        val staged = paired("com.vendor.watch", 22_000L, 30_000L,
            Triple(22_000L, 23_000L, SleepSessionRecord.STAGE_TYPE_LIGHT))
        val awakeOnly = paired("com.vendor.phone", 22_000L, 30_000L,
            Triple(22_000L, 30_000L, SleepSessionRecord.STAGE_TYPE_AWAKE))
        val stageLess = paired("com.vendor.other", 22_000L, 30_000L)

        val clusters = HealthConnectImporter.electDominantSleepSources(listOf(awakeOnly, stageLess, staged))

        assertEquals(1, clusters.size)
        assertEquals(listOf(staged), clusters[0])
    }

    @Test fun recordsFromTheSameSourceInsideTheGapMergeIntoOneNight() {
        // Same watch writes the night in two pieces separated by a 90-minute awake stretch — under
        // the 2h chain gap, they are one cluster and both records stay.
        val first = paired("com.vendor.watch", 22_000L, 25_000L,
            Triple(22_000L, 25_000L, SleepSessionRecord.STAGE_TYPE_LIGHT))
        val second = paired("com.vendor.watch", 30_400L, 32_000L,   // 25_000 + 5_400s gap
            Triple(30_400L, 32_000L, SleepSessionRecord.STAGE_TYPE_REM))

        val clusters = HealthConnectImporter.electDominantSleepSources(listOf(first, second))

        assertEquals(1, clusters.size)
        assertEquals(listOf(first, second), clusters[0])
    }

    @Test fun recordsBeyondTheGapStaySeparateNights() {
        // An afternoon nap and the following night are different clusters — the nap is NOT elected
        // against the night.
        val nap = paired("com.vendor.watch", 50_000L, 53_600L,
            Triple(50_000L, 53_600L, SleepSessionRecord.STAGE_TYPE_LIGHT))
        val night = paired("com.vendor.watch", 80_000L, 108_000L,
            Triple(80_000L, 108_000L, SleepSessionRecord.STAGE_TYPE_DEEP))

        val clusters = HealthConnectImporter.electDominantSleepSources(listOf(night, nap))

        assertEquals(2, clusters.size)
        assertEquals(listOf(nap), clusters[0])   // clusters come out in start order
        assertEquals(listOf(night), clusters[1])
    }

    @Test fun electionReturnsClustersInStartOrderRegardlessOfInputOrder() {
        val early = paired("com.vendor.watch", 10_000L, 14_000L,
            Triple(10_000L, 14_000L, SleepSessionRecord.STAGE_TYPE_LIGHT))
        val late = paired("com.vendor.watch", 100_000L, 120_000L,
            Triple(100_000L, 120_000L, SleepSessionRecord.STAGE_TYPE_DEEP))

        val clusters = HealthConnectImporter.electDominantSleepSources(listOf(late, early))

        assertEquals(listOf(early), clusters[0])
        assertEquals(listOf(late), clusters[1])
    }

    // --- merged stagesJSON ------------------------------------------------------------------------

    @Test fun stagesJsonCarriesTheRealIntervalTimeline() {
        val cluster = listOf(
            paired("com.vendor.watch", 22_000L, 32_000L,
                Triple(22_000L, 25_000L, SleepSessionRecord.STAGE_TYPE_LIGHT),
                Triple(25_000L, 28_000L, SleepSessionRecord.STAGE_TYPE_AWAKE),
                Triple(28_000L, 32_000L, SleepSessionRecord.STAGE_TYPE_DEEP)),
        )

        // The pinned byte shape — fixed `start`,`end`,`stage` key order, canonical vocabulary.
        assertEquals(
            "[{\"start\":22000,\"end\":25000,\"stage\":\"light\"}," +
                "{\"start\":25000,\"end\":28000,\"stage\":\"wake\"}," +
                "{\"start\":28000,\"end\":32000,\"stage\":\"deep\"}]",
            HealthConnectImporter.hcStagesJson(cluster),
        )
    }

    @Test fun stagesJsonMapsEveryHcStageIntoTheCanonicalVocabulary() {
        val cluster = listOf(
            paired("com.vendor.watch", 0L, 800L,
                Triple(0L, 100L, SleepSessionRecord.STAGE_TYPE_AWAKE_IN_BED),
                Triple(100L, 200L, SleepSessionRecord.STAGE_TYPE_OUT_OF_BED),
                Triple(200L, 300L, SleepSessionRecord.STAGE_TYPE_SLEEPING),   // generic asleep -> light
                Triple(300L, 400L, SleepSessionRecord.STAGE_TYPE_REM),
                Triple(400L, 500L, SleepSessionRecord.STAGE_TYPE_UNKNOWN),    // stakes no claim: skipped
                Triple(500L, 800L, SleepSessionRecord.STAGE_TYPE_LIGHT)),
        )

        val arr = JSONArray(HealthConnectImporter.hcStagesJson(cluster)!!)

        assertEquals(listOf("wake", "wake", "light", "rem", "light"),
            (0 until arr.length()).map { arr.getJSONObject(it).getString("stage") })
    }

    @Test fun stageLessClustersEmitNoJson() {
        assertNull(HealthConnectImporter.hcStagesJson(
            listOf(paired("com.vendor.watch", 22_000L, 30_000L))))
    }

    // --- merged efficiency ------------------------------------------------------------------------

    @Test fun efficiencyIsAsleepStageSecondsOverTheMergedSpan() {
        // 22_000..32_000 (10_000s span): 3_000 light + 1_000 awake + 4_000 deep = 7_000 asleep -> 0.7
        val cluster = listOf(
            paired("com.vendor.watch", 22_000L, 32_000L,
                Triple(22_000L, 25_000L, SleepSessionRecord.STAGE_TYPE_LIGHT),
                Triple(25_000L, 26_000L, SleepSessionRecord.STAGE_TYPE_AWAKE),
                Triple(26_000L, 30_000L, SleepSessionRecord.STAGE_TYPE_DEEP)),
        )

        assertEquals(0.7, HealthConnectImporter.hcClusterEfficiency(cluster)!!, 1e-9)
    }

    @Test fun stageLessClustersStayNullRatherThanPerfect() {
        assertNull(HealthConnectImporter.hcClusterEfficiency(
            listOf(paired("com.vendor.watch", 22_000L, 30_000L))))
    }

    @Test fun efficiencyClampsAtOneWhenStagesOverrunTheSpan() {
        // Health Connect bounds each stage inside its own record but can't stop two records from the
        // SAME elected source overlapping — merged, their asleep seconds exceed the cluster span.
        val cluster = listOf(
            paired("com.vendor.watch", 0L, 100L,
                Triple(0L, 100L, SleepSessionRecord.STAGE_TYPE_DEEP)),
            paired("com.vendor.watch", 50L, 150L,
                Triple(50L, 150L, SleepSessionRecord.STAGE_TYPE_DEEP)),
        )

        assertEquals(1.0, HealthConnectImporter.hcClusterEfficiency(cluster)!!, 1e-9)
    }

    @Test fun mergedClusterEfficiencyCoversEveryRecordsStages() {
        // Two same-source pieces merged into one night: asleep seconds sum across BOTH records over
        // the merged 22_000..32_000 span. 4_000 + 1_000 asleep = 5_000 / 10_000 = 0.5.
        val cluster = listOf(
            paired("com.vendor.watch", 22_000L, 26_000L,
                Triple(22_000L, 26_000L, SleepSessionRecord.STAGE_TYPE_LIGHT)),
            paired("com.vendor.watch", 30_000L, 32_000L,
                Triple(30_000L, 31_000L, SleepSessionRecord.STAGE_TYPE_REM)),
        )

        assertEquals(0.5, HealthConnectImporter.hcClusterEfficiency(cluster)!!, 1e-9)
    }
}
