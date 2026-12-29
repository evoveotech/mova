package com.mova.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Transaction
import androidx.room.Upsert
import com.mova.analytics.GoalMeasure
import com.mova.analytics.WeightSeries
import com.mova.analytics.WeightTrendSummary
import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/** Room half of `bodyWeightEntry` — twin of GRDB `BodyWeightStore.swift` (v53 / Room 46,
 *  spec 031).
 *
 *  The book is `bodyWeightEntry` (one row per dated weigh-in the user recorded in MOVA); the
 *  daily `metricSeries` projection under [MOVA_WEIGHT_SOURCE_ID] is HOW the rest of the app sees
 *  it. Every write re-projects the affected day(s) in the same transaction so the two can never
 *  drift — byte-identical to the Swift store, which in turn mirrors `LabMarkerStore`.
 *
 *  NOT a copy of the health-store import: `apple-health`/`health-connect` weights keep living in
 *  their own `metricSeries` and `WeightSeries.merge` unions them per day. */
@Dao
interface BodyWeightDao {

    /** Raw upsert of weigh-in rows by the natural key (UNIQUE index idx_bodyWeightEntry_natural):
     *  re-logging the same (deviceId, takenAt, source) REPLACEs in place rather than duplicating,
     *  mirroring the Swift `ON CONFLICT(deviceId, takenAt, source) DO UPDATE`.
     *  Swift twin: `WhoopStore.insertBodyWeight`. Prefer [upsertBodyWeights] (which also
     *  re-projects); this primitive backs it. */
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertBodyWeightsRaw(rows: List<BodyWeightEntry>)

    /** Full weigh-in history for a device, oldest first (by takenAt).
     *  Swift twin: `WhoopStore.bodyWeights(deviceId:)`. */
    @Query("SELECT * FROM bodyWeightEntry WHERE deviceId = :deviceId ORDER BY takenAt ASC")
    suspend fun bodyWeights(deviceId: String): List<BodyWeightEntry>

    /** Weigh-ins on days in [from, to] (lexicographic yyyy-MM-dd compare), oldest first.
     *  Swift twin: `WhoopStore.bodyWeightsInRange(deviceId:from:to:)`. */
    @Query("SELECT * FROM bodyWeightEntry WHERE deviceId = :deviceId AND day >= :from AND day <= :to ORDER BY takenAt ASC")
    suspend fun bodyWeightsInRange(deviceId: String, from: String, to: String): List<BodyWeightEntry>

    /** One weigh-in by id. Backs the delete/edit-then-reproject flows. */
    @Query("SELECT * FROM bodyWeightEntry WHERE id = :id")
    suspend fun bodyWeightById(id: String): BodyWeightEntry?

    /** Latest value for a (deviceId, day) cell (greatest takenAt), or null if the day has no
     *  weigh-in left. The latest-per-day projection rule — same rule the Health import applies. */
    @Query("SELECT weightKg FROM bodyWeightEntry WHERE deviceId = :deviceId AND day = :day ORDER BY takenAt DESC LIMIT 1")
    suspend fun latestForDay(deviceId: String, day: String): Double?

    @Query("DELETE FROM bodyWeightEntry WHERE id = :id")
    suspend fun deleteBodyWeightRaw(id: String)

    /** metricSeries projection primitives — same table WhoopDao reads/writes. */
    @Upsert
    suspend fun upsertMetricSeries(rows: List<MetricSeriesRow>)

    @Query("DELETE FROM metricSeries WHERE deviceId = :deviceId AND day = :day AND key = :key")
    suspend fun deleteMetricSeriesPoint(deviceId: String, day: String, key: String)

    /** Daily weight cells of one imported source over [from, to] — the union's imported tier.
     *  Swift analogue: `Repository`'s `store.metricSeries(deviceId:key:from:to:)` calls in
     *  `RepositoryWeight.swift`. */
    @Query("SELECT * FROM metricSeries WHERE deviceId = :deviceId AND key = :key AND day >= :from AND day <= :to ORDER BY day ASC")
    suspend fun metricSeries(deviceId: String, key: String, from: String, to: String): List<MetricSeriesRow>

    /**
     * Upsert weigh-ins, then re-project each touched day into `metricSeries` under
     * [MOVA_WEIGHT_SOURCE_ID]. Idempotent by natural key; LATEST-per-day wins in the projection.
     * Atomic — the write and the projection can't diverge.
     * Swift twin: `WhoopStore.upsertBodyWeights`.
     */
    @Transaction
    suspend fun upsertBodyWeights(rows: List<BodyWeightEntry>) {
        if (rows.isEmpty()) return
        insertBodyWeightsRaw(rows)
        val cells = rows.map { it.deviceId to it.day }.toSet()
        for ((deviceId, day) in cells) reprojectDay(deviceId, day)
    }

    /**
     * Delete one weigh-in by id; if it was the last measurement for its day the projected cell is
     * removed, otherwise the projection is recomputed from the remainder. Returns true if a row
     * was deleted. Swift twin: `WhoopStore.deleteBodyWeight`.
     */
    @Transaction
    suspend fun deleteBodyWeight(id: String): Boolean {
        val row = bodyWeightById(id) ?: return false
        deleteBodyWeightRaw(id)
        reprojectDay(row.deviceId, row.day)
        return true
    }

    /**
     * Replace the weigh-in [id] with [row] in ONE transaction: an edit keeps the row's id but may
     * move its instant (a new natural key) and its day, so BOTH days are re-projected. Returns the
     * row that was replaced, or null when [id] is unknown — nothing is written then. Deleting
     * first and writing in a second call lost the weigh-in whenever the write failed.
     * Swift twin: `WhoopStore.replaceBodyWeight`.
     */
    @Transaction
    suspend fun replaceBodyWeight(id: String, row: BodyWeightEntry): BodyWeightEntry? {
        val old = bodyWeightById(id) ?: return null
        deleteBodyWeightRaw(id)
        insertBodyWeightsRaw(listOf(row))
        reprojectDay(old.deviceId, old.day)
        if (row.deviceId != old.deviceId || row.day != old.day) reprojectDay(row.deviceId, row.day)
        return old
    }

    /** Recompute the `metricSeries` projection (under [MOVA_WEIGHT_SOURCE_ID]) for one day from
     *  the CURRENT rows: latest-per-day wins; no measurement → drop the projected cell.
     *  Swift twin: `WhoopStore.reprojectWeightCells`. */
    @Transaction
    suspend fun reprojectDay(deviceId: String, day: String) {
        val latest = latestForDay(deviceId, day)
        if (latest != null) {
            upsertMetricSeries(listOf(MetricSeriesRow(MOVA_WEIGHT_SOURCE_ID, day, BODY_WEIGHT_METRIC_KEY, latest)))
        } else {
            deleteMetricSeriesPoint(MOVA_WEIGHT_SOURCE_ID, day, BODY_WEIGHT_METRIC_KEY)
        }
    }

    companion object {
        /** The constant device-id the daily weight projection is written under.
         *  Swift twin: `WhoopStore.movaWeightSourceId`. */
        const val MOVA_WEIGHT_SOURCE_ID = "mova-weight"

        /** The metric key both the projection and the health-store import use.
         *  Swift twin: `WhoopStore.bodyWeightMetricKey`. */
        const val BODY_WEIGHT_METRIC_KEY = "weight"
    }
}

/**
 * Wearer operations over `bodyWeightEntry` + the union series — every write keeps the table and
 * its `mova-weight` projection in lockstep through the DAO, every read resolves through the pure
 * `WeightSeries` / `WeightTrendSummary` twins. Kotlin analogue of the Swift `Repository` weight
 * facade (`RepositoryWeight.swift`, spec 031) — same split as `ScheduledSessionStore`.
 */
internal class BodyWeightStore(
    private val dao: BodyWeightDao,
    private val zoneId: () -> ZoneId = { ZoneId.systemDefault() },
    private val now: () -> Instant = { Instant.now() },
) {
    constructor(db: WhoopDatabase) : this(db.bodyWeightDao())

    /** Local-day key in the device's zone. Swift twin: `Repository.localDayKey`. */
    private fun localDayKey(at: Instant): String = at.atZone(zoneId()).toLocalDate().toString()

    /** The canonical daily weight series over `[from, to]` (yyyy-MM-dd), oldest first — MOVA
     *  weigh-ins unioned over the phone-store imports.
     *  Swift twin: `Repository.weightSeries(from:to:)`. */
    suspend fun weightSeries(from: String, to: String): List<WeightSeries.WeightPoint> {
        val manual = dao.metricSeries(BodyWeightDao.MOVA_WEIGHT_SOURCE_ID,
                                      BodyWeightDao.BODY_WEIGHT_METRIC_KEY, from, to)
            .map { WeightSeries.DayValue(it.day, it.value) }
        return WeightSeries.merge(manual, importedDays(from, to))
    }

    /** The canonical daily weight series of the last [days], oldest first.
     *  Swift twin: `Repository.weightSeriesLast(days:)`. */
    suspend fun weightSeriesLast(days: Int = 4000): List<WeightSeries.WeightPoint> {
        val now = now()
        return weightSeries(from = localDayKey(now.minusSeconds(days * 86_400L)),
                            to = localDayKey(now.plusSeconds(86_400)))
    }

    /** The same resolution as plain day/value pairs, for callers feeding a chart or a fold.
     *  Swift twin: `Repository.weightDailyValues`. */
    suspend fun weightDailyValues(days: Int = 4000): List<WeightSeries.DayValue> =
        weightSeriesLast(days).map { WeightSeries.DayValue(it.day, it.value) }

    /** The smoothed weight summary the weight surfaces share — one accessor rather than each
     *  screen folding its own series.
     *  Swift twin: `Repository.weightTrendSummary`. */
    suspend fun weightTrendSummary(days: Int = 4000): WeightTrendSummary? {
        val zone = zoneId()
        val dated = weightSeriesLast(days).mapNotNull { p ->
            WeightSeries.dateForDay(p.day, zone)
                ?.let { GoalMeasure.DatedSample(it.epochSecond.toDouble(), p.value) }
        }
        return WeightTrendSummary.summarize(dated, now().epochSecond.toDouble())
    }

    /** The dated smoothed line a weight chart draws — same fold as [weightTrendSummary].
     *  Swift twin: `Repository.weightSmoothedSeries`. */
    suspend fun weightSmoothedSeries(days: Int = 4000): List<GoalMeasure.DatedSample> {
        val zone = zoneId()
        val dated = weightSeriesLast(days).mapNotNull { p ->
            WeightSeries.dateForDay(p.day, zone)
                ?.let { GoalMeasure.DatedSample(it.epochSecond.toDouble(), p.value) }
        }
        return WeightTrendSummary.smoothedSeries(dated)
    }

    /** The weigh-in history for the detail list, newest first.
     *  Swift twin: `Repository.weightEntries`. */
    suspend fun weightEntries(days: Int = 4000): List<WeightSeries.WeightEntry> {
        val now = now()
        val from = localDayKey(now.minusSeconds(days * 86_400L))
        val to = localDayKey(now.plusSeconds(86_400))
        val manual = dao.bodyWeightsInRange(BodyWeightDao.MOVA_WEIGHT_SOURCE_ID, from, to)
            .map { it.toWeighIn() }
        return WeightSeries.mergeEntries(manual, importedDays(from, to))
    }

    /** The imported-tier daily cells for `[from, to]` — apple-health ∪ health-connect.
     *  Named so `weightSeries` and `weightEntries` cannot drift into reading two different
     *  imported sets. Swift twin: `Repository.weightSeriesImported` (private). */
    private suspend fun importedDays(from: String, to: String): List<WeightSeries.DayValue> {
        val apple = dao.metricSeries(WhoopRepository.APPLE_HEALTH_SOURCE,
                                     BodyWeightDao.BODY_WEIGHT_METRIC_KEY, from, to)
        val healthConnect = dao.metricSeries(WhoopRepository.HEALTH_CONNECT_SOURCE,
                                             BodyWeightDao.BODY_WEIGHT_METRIC_KEY, from, to)
        return (apple + healthConnect).map { WeightSeries.DayValue(it.day, it.value) }
    }

    /** The most recent measurement from EITHER source, or null when nothing has ever been
     *  recorded. The window is `GoalMeasure.WEIGHT_WINDOW_DAYS` — the same 90 days goal tracking
     *  judges a weight goal over.
     *  Swift twin: `Repository.latestWeightKg`. */
    suspend fun latestWeightKg(): Double? =
        weightSeriesLast(GoalMeasure.WEIGHT_WINDOW_DAYS).lastOrNull()?.value

    // MARK: - Writes

    /** Record a weigh-in. [at] is the instant it was taken, which may be in the past — someone
     *  entering yesterday's scale reading is the ordinary case, not an edge case.
     *  Returns the stored row. Swift twin: `Repository.logWeight`. */
    suspend fun logWeight(
        kg: Double,
        at: Instant = now(),
        note: String? = null,
        source: WeightSeries.WeightSource = WeightSeries.WeightSource.MANUAL,
        waterMark: String? = null,
    ): BodyWeightEntry? {
        if (kg <= 0) return null
        val row = BodyWeightEntry(
            id = UUID.randomUUID().toString(),
            deviceId = BodyWeightDao.MOVA_WEIGHT_SOURCE_ID,
            day = localDayKey(at),
            takenAt = at.epochSecond,
            weightKg = kg,
            source = source.storageToken,
            note = note?.takeIf { it.isNotEmpty() },
            waterMark = waterMark,
        )
        dao.upsertBodyWeights(listOf(row))
        return row
    }

    /** Edit an existing weigh-in in place, keeping its id. A changed instant may move it to
     *  another day, so `replaceBodyWeight` re-projects BOTH the old and the new day.
     *  Swift twin: `Repository.updateWeight`. */
    suspend fun updateWeight(
        id: String,
        kg: Double,
        at: Instant,
        note: String?,
        waterMark: String? = null,
    ): Boolean {
        if (kg <= 0) return false
        val existing = dao.bodyWeights(BodyWeightDao.MOVA_WEIGHT_SOURCE_ID)
            .firstOrNull { it.id == id } ?: return false
        val row = BodyWeightEntry(
            id = id,
            deviceId = BodyWeightDao.MOVA_WEIGHT_SOURCE_ID,
            day = localDayKey(at),
            takenAt = at.epochSecond,
            weightKg = kg,
            source = existing.source,
            note = note?.takeIf { it.isNotEmpty() },
            waterMark = waterMark,
        )
        return dao.replaceBodyWeight(id, row) != null
    }

    /** Delete a weigh-in MOVA owns. Imported days are not deletable here — `WeightEntry.isEditable`
     *  is what the UI gates on, and this returns false for an id not under `mova-weight` rather
     *  than pretending. Swift twin: `Repository.deleteWeight`. */
    suspend fun deleteWeight(id: String): Boolean {
        // Only mova-weight rows are MOVA's to delete: an id that exists under another deviceId
        // is not the wearer's weigh-in (mirrors the Swift list-scan rather than a by-id fetch).
        val owned = dao.bodyWeights(BodyWeightDao.MOVA_WEIGHT_SOURCE_ID).any { it.id == id }
        if (!owned) return false
        return dao.deleteBodyWeight(id)
    }

    private fun BodyWeightEntry.toWeighIn() = WeightSeries.ManualWeighIn(
        id = id, day = day, weightKg = weightKg,
        takenAt = Instant.ofEpochSecond(takenAt), note = note, waterMark = waterMark,
    )
}
