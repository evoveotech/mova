package com.mova.ingest

import android.content.Context
import android.net.Uri
import com.mova.data.ImportSummary
import com.mova.data.WhoopRepository
import com.mova.data.WorkoutRow
import org.json.JSONArray
import org.json.JSONObject
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Imports strength-training history from a lifting tracker into the local Room store, as one
 * "Strength Training" [WorkoutRow] per workout (source "lifting").
 *
 * Kotlin mirror of the macOS/iOS source of truth
 *   Packages/StrandImport/Sources/StrandImport/LiftingImporter.swift
 * so the same formats, the same volume-load arithmetic and the same honest labelling apply on
 * every platform:
 *
 *   • Hevy CSV export        — one row per set; grouped into a session by (title + start_time).
 *   • Hevy Web API response  — `GET /v1/workouts`, already grouped into `workouts[]
 *                              .exercises[].sets[]`. Parsing only ([parseHevyAPI]); no client yet.
 *   • Liftosaur JSON export  — a `history` array of records with `startTime`/`endTime` (ms) and
 *                              nested `entries[].sets[]`.
 *   • Strong CSV export      — one row per set (Date, Workout Name, Exercise Name, Set Order,
 *                              Weight, Reps), grouped by (workout name + start); `Duration` gives
 *                              the session its end. The `Weight` column carries NO unit: a
 *                              unit-bearing header wins when present, otherwise the caller's
 *                              [strongWeightUnit] assumption applies and is named in the result.
 *   • FitNotes CSV export    — one row per set (Date, Exercise, Category, Weight (kg|lbs), Reps).
 *                              No workout boundary in the export: all sets of one calendar day fold
 *                              into ONE session anchored at local noon.
 *
 * The headline figure is a TRANSPARENT volume load — Σ(weight × reps) across the working sets —
 * surfaced as a training-VOLUME estimate, never a measured cardiovascular strain: the rows carry no
 * `strain`, so imported lifting never feeds the HR-based Effort score. Weights normalise to
 * kilograms (Hevy `weight_kg` is kg; lb columns and Liftosaur's `lb` unit convert). Tolerant
 * throughout: a malformed set / record is skipped and counted, never fatal. Parsing is pure
 * ([parseHevy] / [parseHevyAPI] / [parseLiftosaur]) so it is JVM unit-testable (LiftingImporterTest).
 */
object LiftingImporter {

    /** Room deviceId / workout source for everything this importer writes — identical to the Swift lane. */
    const val SOURCE_ID = "lifting"

    /** Sport name every imported lifting session is filed under (maps to the dumbbell icon). */
    const val SPORT = "Strength Training"

    private const val SOURCE_LABEL = "Lifting"

    /** Pounds → kilograms (exact avoirdupois definition). */
    internal const val LB_TO_KG = 0.45359237

    /** Input ceiling — a lifting export is small; 64 MB is already generous. */
    private const val MAX_BYTES = 64L shl 20

    enum class Format { HEVY_CSV, LIFTOSAUR_JSON, STRONG_CSV, FITNOTES_CSV }

    /**
     * The weight unit a Strong export's bare `Weight` column is read as when the file itself names
     * no unit. Strong writes the user's display unit unlabeled, so the honest answer is the caller's
     * assumption — surfaced back out via `Result.strongAssumedUnit`. Mirrors the Swift
     * `StrongWeightUnit` (kg/lb).
     */
    enum class StrongWeightUnit { KG, LB }

    // MARK: - One parsed session (mirrors Swift LiftingSession)

    data class Session(
        val startTs: Long,        // unix seconds, UTC
        val endTs: Long,          // unix seconds, UTC (== startTs when no end)
        val volumeLoadKg: Double, // Σ(weight_kg × reps) over counted sets
        val setCount: Int,
        val exerciseCount: Int,
        val totalReps: Int,
        val topSetKg: Double?,
        val title: String?,
    ) {
        /** Duration in seconds, or null when start == end. */
        val durationS: Double? get() = (endTs - startTs).takeIf { it > 0 }?.toDouble()

        /**
         * The honest one-line note stored on the workout row, e.g.
         * "Strength · volume load 12,400 kg · 18 sets · 5 exercises". Explicitly a training-VOLUME
         * estimate, not a strain — the row carries no `strain`, so it never feeds Effort.
         */
        fun volumeLoadNote(): String {
            val parts = ArrayList<String>(3)
            if (volumeLoadKg > 0) parts.add("volume load ${groupedKg(volumeLoadKg)} kg")
            parts.add("$setCount set${if (setCount == 1) "" else "s"}")
            if (exerciseCount > 0) parts.add("$exerciseCount exercise${if (exerciseCount == 1) "" else "s"}")
            val body = "Strength · " + parts.joinToString(" · ")
            return if (!title.isNullOrEmpty()) "$title: $body" else body
        }
    }

    data class Result(
        val sessions: List<Session>,
        val skipped: Int,
        val firstDay: String?,
        val lastDay: String?,
        /**
         * The weight unit the caller's assumption supplied — set ONLY when a Strong export carried
         * no unit-bearing weight header, so the summary can name the assumption ("weights read as
         * lb"). null for every other format and for a Strong export whose header named its own unit.
         */
        val strongAssumedUnit: StrongWeightUnit? = null,
    )

    // MARK: - Public entry point (UI calls this)

    /**
     * Read the SAF [uri], auto-detect the format (Hevy CSV / Liftosaur JSON / Strong CSV /
     * FitNotes CSV), parse it, upsert one workout per session under [deviceId] (defaults to
     * "lifting"), and return an [ImportSummary]. [strongWeightUnit] is the assumed unit for a
     * Strong export whose `Weight` column names no unit — the summary names it when used.
     */
    suspend fun importExport(
        context: Context,
        uri: Uri,
        repo: WhoopRepository,
        deviceId: String = SOURCE_ID,
        strongWeightUnit: StrongWeightUnit = StrongWeightUnit.KG,
    ): ImportSummary {
        val bytes: ByteArray = try {
            context.contentResolver.openInputStream(uri)?.use { it.readCapped(MAX_BYTES) }
                ?: return ImportSummary.failure(SOURCE_LABEL, "Could not open the selected file.")
        } catch (e: Exception) {
            return ImportSummary.failure(SOURCE_LABEL, "Could not read the file: ${e.message ?: "unknown error"}")
        }

        val result = parse(bytes, strongWeightUnit = strongWeightUnit)
        if (result.sessions.isEmpty()) {
            return ImportSummary.failure(
                SOURCE_LABEL,
                "No workouts found - point at a Hevy CSV, Liftosaur JSON, Strong CSV or FitNotes CSV export.",
            )
        }

        val rows = result.sessions.map { s ->
            WorkoutRow(
                deviceId = deviceId,
                startTs = s.startTs,
                endTs = s.endTs,
                sport = SPORT,
                source = SOURCE_ID,
                durationS = s.durationS,
                energyKcal = null,
                avgHr = null,
                maxHr = null,
                strain = null,             // never a fabricated cardiovascular strain
                distanceM = null,
                zonesJSON = null,
                notes = s.volumeLoadNote(),
            )
        }

        repo.upsertDevice(deviceId, name = "Lifting log")
        repo.upsertWorkouts(rows)

        val totalVolume = result.sessions.sumOf { it.volumeLoadKg }
        return ImportSummary(
            source = SOURCE_LABEL,
            counts = linkedMapOf("workouts" to rows.size),
            firstDay = result.firstDay,
            lastDay = result.lastDay,
            message = buildString {
                append("Imported ${rows.size} workout")
                if (rows.size != 1) append("s")
                if (totalVolume > 0) append(" (${groupedKg(totalVolume)} kg total volume)")
                if (result.firstDay != null && result.lastDay != null && result.firstDay != result.lastDay) {
                    append(" from ${result.firstDay} to ${result.lastDay}")
                }
                result.strongAssumedUnit?.let { unit ->
                    append("; weights read as ${unit.name.lowercase()} and stored as kg")
                }
                if (result.skipped > 0) append(", ${result.skipped} skipped")
                append(".")
            },
        )
    }

    // MARK: - Detection + dispatch

    /**
     * Best-effort format sniff: a leading `{`/`[` (after whitespace / BOM) reads as JSON (Liftosaur);
     * otherwise the CSV header line decides — a `category` column marks FitNotes, a
     * `workout_name` + `set_order` pair marks Strong, everything else stays a Hevy CSV.
     */
    internal fun detectFormat(data: ByteArray): Format {
        for (b in data.take(64)) {
            when (b.toInt() and 0xFF) {
                0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF -> continue // whitespace / UTF-8 BOM
                '{'.code, '['.code -> return Format.LIFTOSAUR_JSON
                else -> return csvFormat(CsvTable.fromData(data).normalizedHeaders)
            }
        }
        return Format.HEVY_CSV
    }

    /**
     * Which CSV lane a header row belongs to. FitNotes is the only format with a `category`
     * column; Strong is the only one naming both `workout_name` and `set_order`; Hevy keeps the
     * default so an unrecognised CSV still lands in the most tolerant lane.
     */
    internal fun csvFormat(headers: List<String>): Format {
        val set = headers.toSet()
        if (set.contains("category") &&
            set.intersect(setOf("weight_kg", "weight_lbs", "weight_lb", "weight")).isNotEmpty()
        ) {
            return Format.FITNOTES_CSV
        }
        if (set.contains("workout_name") && set.contains("set_order")) {
            return Format.STRONG_CSV
        }
        return Format.HEVY_CSV
    }

    /**
     * Does the header row carry a unit-bearing weight column? Shared by the parser and the UI,
     * which asks kg-vs-lb only when this is null.
     */
    internal fun strongHeaderUnit(headers: List<String>): StrongWeightUnit? {
        val set = headers.toSet()
        return when {
            set.contains("weight_lb") || set.contains("weight_lbs") -> StrongWeightUnit.LB
            set.contains("weight_kg") -> StrongWeightUnit.KG
            else -> null
        }
    }

    /**
     * True when [data] is a Strong export whose weight column names no unit — i.e. the caller's
     * assumption is the only unit information available, so the UI should ask before importing.
     */
    fun strongNeedsUnitChoice(data: ByteArray): Boolean {
        if (detectFormat(data) != Format.STRONG_CSV) return false
        return strongHeaderUnit(CsvTable.fromData(data).normalizedHeaders) == null
    }

    /**
     * Parse raw bytes, auto-detecting the format.
     *
     * [zone] interprets zoneless local wall-clock timestamps (#649) — Hevy's "12 Jun 2026, 18:30"
     * and Strong's "2026-06-12 18:30:00"; defaults to the device timezone. Liftosaur stamps are
     * absolute epoch ms and FitNotes days are local-midday anchored, both zone-agnostic.
     * [strongWeightUnit] is the assumed unit for a Strong export whose `Weight` column names no
     * unit (see [parseStrong]).
     */
    internal fun parse(
        data: ByteArray,
        zone: ZoneId = ZoneId.systemDefault(),
        strongWeightUnit: StrongWeightUnit = StrongWeightUnit.KG,
    ): Result =
        when (detectFormat(data)) {
            Format.HEVY_CSV -> parseHevy(CsvTable.fromData(data), zone)
            Format.LIFTOSAUR_JSON ->
                parseLiftosaur(Bom.stripString(String(Bom.stripUtf8(data), Charsets.UTF_8)))
            Format.STRONG_CSV -> parseStrong(CsvTable.fromData(data), zone, strongWeightUnit)
            Format.FITNOTES_CSV -> parseFitNotes(CsvTable.fromData(data), zone)
        }

    // MARK: - Hevy CSV

    /**
     * Parse a Hevy CSV (one row per set) into one session per workout.
     *
     * Hevy writes zoneless **local wall-clock** timestamps (e.g. "12 Jun 2026, 18:30"), so a session
     * logged at 18:30 must land at 18:30 in [zone], not 18:30 UTC (#649). The export carries no
     * offset, so the device timezone is the honest interpretation; defaults to [ZoneId.systemDefault]
     * and is injectable for deterministic tests.
     */
    internal fun parseHevy(table: CsvTable, zone: ZoneId = ZoneId.systemDefault()): Result {
        // Grouped by (title, start_time); the start_time string alone is a stable key, title
        // disambiguates the rare same-second back-to-back log.
        val order = ArrayList<String>()
        val byKey = LinkedHashMap<String, HevyAcc>()
        var skipped = 0

        for (row in table.rows) {
            val startRaw = row.cell("start_time", "start", "date")
            val start = startRaw?.let { parseEpochSeconds(it, zone) }
            if (startRaw == null || start == null) { skipped++; continue }

            val title = row.cell("title", "workout_name", "name")
            val exercise = row.cell("exercise_title", "exercise_name", "exercise") ?: ""
            val setType = (row.cell("set_type", "type") ?: "").lowercase()

            val weightKg: Double? = (row.double("weight_kg", "weight", "weight_kgs")
                ?: row.double("weight_lb", "weight_lbs", "weight_lbf")?.let { it * LB_TO_KG })
                ?.takeIf { it.isFinite() }
            // Crafted-import guard (parity with Swift): Kotlin's Double.toInt() SATURATES a
            // non-finite/out-of-range value (NaN→0, +inf→MAX) and would store garbage rather than
            // crash; bound reps to a sane finite range and drop-and-skip otherwise so both platforms
            // reject the same hostile CSV (e.g. reps "1e9999" → +inf).
            val reps = boundedReps(row.double("reps", "rep_count"))

            val key = "${title ?: ""}|$startRaw"
            val acc = byKey.getOrPut(key) { order.add(key); HevyAcc(start, title, zone) }
            row.cell("end_time", "end")?.let { acc.endRaw = it }
            acc.add(exercise, setType, weightKg, reps)
        }

        return finishHevy(order.mapNotNull { byKey[it] }, skipped)
    }

    /**
     * Parse a Hevy Web API `GET /v1/workouts` response body into one session per workout.
     *
     * The envelope is verified against Hevy's published OpenAPI spec: `{ page, page_count,
     * workouts[] }`, a workout carrying `start_time` / `end_time` / `title` and
     * `exercises[].sets[]` with `type`, `weight_kg` and `reps`. A bare array is also accepted so a
     * caller that has already unwrapped a page can hand the list straight over.
     *
     * Folds through the same [HevyAcc] as the CSV lane, so the two cannot disagree about what counts
     * as work. `type` is one of `normal`, `warmup`, `dropset` and `failure`; only `warmup` is
     * excluded, because a dropset and a set taken to failure are work and dropping them would
     * under-report a hard session.
     *
     * Kotlin mirror of `LiftingImporter.parseHevyAPI` in the Swift source of truth. Pure, so it is
     * JVM-testable without a network client — which is deliberate: there is no client yet, and the
     * transport question (where an API key lives in an offline-first app) is unanswered.
     */
    internal fun parseHevyAPI(data: ByteArray, zone: ZoneId = ZoneId.systemDefault()): Result {
        val text = Bom.stripString(String(Bom.stripUtf8(data), Charsets.UTF_8)).trim()
        val workouts: JSONArray = (
            if (text.startsWith("[")) runCatching { JSONArray(text) }.getOrNull()
            else runCatching { JSONObject(text) }.getOrNull()?.optJSONArray("workouts")
            ) ?: return Result(emptyList(), 0, null, null)

        val accs = ArrayList<HevyAcc>(workouts.length())
        var skipped = 0
        for (i in 0 until workouts.length()) {
            val acc = workouts.optJSONObject(i)?.let { hevyAccumulator(it, zone) }
            if (acc == null) { skipped++; continue }
            accs.add(acc)
        }
        return finishHevy(accs, skipped)
    }

    /**
     * Fold ONE workout object from the Hevy API into an accumulator, or null when it carries no
     * usable start (no start means no window to attach a session to).
     *
     * Shared by [parseHevyAPI] and the workout-events lane, which receives the SAME workout shape
     * wrapped in an `updated` event. Factored out so an edit arriving over events cannot fold
     * differently from the same workout arriving over a page.
     */
    internal fun hevyAccumulator(w: JSONObject, zone: ZoneId): HevyAcc? {
        val start = w.optString("start_time").ifEmpty { null }?.let { parseEpochSeconds(it, zone) }
            ?: return null
        val acc = HevyAcc(start, w.optString("title").trim().ifEmpty { null }, zone)
        // Resolved through the same parseEpochSeconds the CSV lane uses, so the API and CSV paths
        // cannot disagree about an end time.
        acc.endRaw = w.optString("end_time").ifEmpty { null }

        val exercises = w.optJSONArray("exercises") ?: JSONArray()
        for (e in 0 until exercises.length()) {
            val ex = exercises.optJSONObject(e) ?: continue
            val exTitle = ex.optString("title")
            val sets = ex.optJSONArray("sets") ?: JSONArray()
            for (si in 0 until sets.length()) {
                val set = sets.optJSONObject(si) ?: continue
                acc.add(
                    exercise = exTitle,
                    setType = set.optString("type", "normal").lowercase(),
                    weightKg = jsonDouble(set.opt("weight_kg")),
                    reps = boundedReps(jsonDouble(set.opt("reps"))),
                )
            }
        }
        return acc
    }

    /** Mutable per-session tally while folding Hevy set rows. */
    internal class HevyAcc(val start: Long, val title: String?, val zone: ZoneId) {
        var endRaw: String? = null
        /**
         * An absolute end supplied directly (Strong's `Duration` column resolves to one) — wins over
         * [endRaw], which stays the zoneless-string lane Hevy uses.
         */
        var endOverrideEpochSeconds: Long? = null
        var volume = 0.0
        var sets = 0
        var reps = 0
        var top: Double? = null
        val exercises = HashSet<String>()

        /**
         * Count a set. Warm-up sets are excluded from the working-volume figure (Hevy marks them
         * `set_type = "warmup"`); a completed bodyweight/duration set still counts toward set/rep
         * context but adds no volume.
         */
        fun add(exercise: String, setType: String, weightKg: Double?, reps: Int?) {
            if (exercise.isNotEmpty()) exercises.add(exercise.lowercase())
            if (setType == "warmup" || setType == "warm_up" || setType == "warm-up") return
            sets++
            if (reps != null && reps > 0) this.reps += reps
            if (weightKg != null && weightKg > 0) {
                top = maxOf(top ?: 0.0, weightKg)
                if (reps != null && reps > 0) volume += weightKg * reps
            }
        }

        fun toSession(): Session? {
            if (sets == 0) return null
            val end = endOverrideEpochSeconds
                ?: endRaw?.let { parseEpochSeconds(it, zone) } ?: start
            return Session(
                startTs = start,
                endTs = if (end >= start) end else start,
                volumeLoadKg = volume,
                setCount = sets,
                exerciseCount = exercises.size,
                totalReps = reps,
                topSetKg = top,
                title = title,
            )
        }
    }

    // MARK: - Strong CSV

    /**
     * Parse a Strong CSV export (one row per set) into one session per workout.
     *
     * Strong writes `Date` as zoneless `yyyy-MM-dd HH:mm:ss` — resolved in [zone] through the same
     * [parseEpochSeconds] the Hevy lane uses (#649). A session groups by (workout name + start); the
     * `Duration` column (`H:MM:SS` or `MM:SS`) supplies the end, since the export stamps no per-row
     * end time. A row with no positive `Reps` — a duration/distance set Strong logged without reps —
     * is skipped and counted.
     *
     * `Weight` carries NO unit in a stock Strong export: a unit-bearing header (`Weight (lb)`,
     * `Weight (kg)` …) wins when present; otherwise [weightUnit] is assumed and reported back on the
     * result as `strongAssumedUnit` so the summary can name it.
     */
    internal fun parseStrong(
        table: CsvTable,
        zone: ZoneId = ZoneId.systemDefault(),
        weightUnit: StrongWeightUnit,
    ): Result {
        // Unit-bearing headers win over the caller's assumption — normalized keys mean
        // `Weight (lb)` / `Weight (lbs)` land as `weight_lb` / `weight_lbs` and `Weight (kg)` as
        // `weight_kg`, the same aliases the Hevy lane reads.
        val headerUnit = strongHeaderUnit(table.normalizedHeaders)
        val effectiveUnit = headerUnit ?: weightUnit

        val order = ArrayList<String>()
        val byKey = LinkedHashMap<String, HevyAcc>()
        var skipped = 0

        for (row in table.rows) {
            val startRaw = row.cell("date", "start_time", "start")
            val start = startRaw?.let { parseEpochSeconds(it, zone) }
            if (startRaw == null || start == null) { skipped++; continue }

            val title = row.cell("workout_name", "title", "name")
            val exercise = row.cell("exercise_name", "exercise_title", "exercise") ?: ""
            val reps = boundedReps(row.double("reps", "rep_count"))
            // A set row without positive reps is a duration/distance set — skipped and counted, same
            // as a malformed row: it contributes nothing to a volume-load session either way.
            if (reps == null || reps <= 0) { skipped++; continue }

            val weightKg = strongWeightKg(row, effectiveUnit)

            val key = "${title ?: ""}|$startRaw"
            val acc = byKey.getOrPut(key) {
                order.add(key)
                HevyAcc(start, title, zone).also { a ->
                    a.endOverrideEpochSeconds = row.cell("duration", "duration_s")
                        ?.let { parseStrongDuration(it) }
                        ?.let { start + it }
                }
            }
            acc.add(exercise, "", weightKg, reps)
        }

        val result = finishHevy(order.mapNotNull { byKey[it] }, skipped)
        return result.copy(strongAssumedUnit = if (headerUnit == null) weightUnit else null)
    }

    /**
     * A Strong set's weight in kg: prefer a unit-bearing column; else read bare `Weight` under the
     * effective unit (header-named or caller-assumed). Non-finite is rejected exactly as the Hevy
     * lane rejects it.
     */
    private fun strongWeightKg(row: Map<String, String>, fallbackUnit: StrongWeightUnit): Double? {
        row.double("weight_kg", "weight_kgs")?.let { return if (it.isFinite()) it else null }
        row.double("weight_lb", "weight_lbs", "weight_lbf")?.let {
            val kg = it * LB_TO_KG
            return if (kg.isFinite()) kg else null
        }
        val raw = row.double("weight") ?: return null
        if (!raw.isFinite()) return null
        return if (fallbackUnit == StrongWeightUnit.LB) raw * LB_TO_KG else raw
    }

    /**
     * Strong's `Duration` column: `H:MM:SS` or `MM:SS` → seconds. null when absent or unparseable —
     * the session then keeps start == end, same as every other end-less lane.
     */
    internal fun parseStrongDuration(raw: String): Long? {
        val parts = raw.split(":").map { it.trim().toDoubleOrNull() }
        if (parts.size != 2 && parts.size != 3) return null
        if (parts.any { it == null || it < 0 || !it.isFinite() }) return null
        val v = parts.map { it!! }
        return if (parts.size == 3) {
            (v[0] * 3600 + v[1] * 60 + v[2]).toLong()
        } else {
            (v[0] * 60 + v[1]).toLong()
        }
    }

    // MARK: - FitNotes CSV

    /**
     * Parse a FitNotes CSV export (one row per set) into one session per day.
     *
     * FitNotes exports no workout boundary and no clock time — only a `Date` — so all sets of one
     * calendar day fold into ONE session anchored at local **noon** in [zone] (a neutral placement;
     * any fixed hour would be as unverifiable). The session's end equals its start (no duration to
     * claim). A row without positive `Reps` — a cardio/distance row — is skipped and counted.
     *
     * The weight column names its own unit: `Weight (kg)` and `Weight (lbs)`/`Weight (lb)` are both
     * honoured; a bare `Weight` column reads as kg — FitNotes' own default display unit.
     */
    internal fun parseFitNotes(table: CsvTable, zone: ZoneId = ZoneId.systemDefault()): Result {
        val order = ArrayList<String>()
        val byKey = LinkedHashMap<String, HevyAcc>()
        var skipped = 0

        for (row in table.rows) {
            val dayRaw = row.cell("date", "day")
            val noon = dayRaw?.let { fitnotesNoon(it, zone) }
            if (dayRaw == null || noon == null) { skipped++; continue }

            val exercise = row.cell("exercise", "exercise_name") ?: ""
            val reps = boundedReps(row.double("reps", "rep_count"))
            if (reps == null || reps <= 0) { skipped++; continue }

            // Unit-bearing columns win; a bare `weight` column is kg (FitNotes' default).
            val weightKg: Double? = (
                row.double("weight_kg", "weight_kgs")
                    ?: row.double("weight_lb", "weight_lbs", "weight_lbf")?.let { it * LB_TO_KG }
                    ?: row.double("weight")
                )?.takeIf { it.isFinite() }

            val acc = byKey.getOrPut(dayRaw) { order.add(dayRaw); HevyAcc(noon, null, zone) }
            acc.add(exercise, "", weightKg, reps)
        }

        return finishHevy(order.mapNotNull { byKey[it] }, skipped)
    }

    /**
     * FitNotes `Date` at local noon in [zone]. The export's date-only stamp (`dd/MM/yyyy` is its
     * stock form; `dd-MM-yyyy` and ISO `yyyy-MM-dd` are tolerated) resolves the day and the noon
     * placement in one step — no manual component math a DST-gap day could make ambiguous.
     */
    internal fun fitnotesNoon(raw: String, zone: ZoneId): Long? {
        val t = raw.trim()
        if (t.isEmpty()) return null
        for (fmt in FITNOTES_DAY_FORMATTERS) {
            runCatching {
                return java.time.LocalDate.parse(t, fmt)
                    .atTime(12, 0).atZone(zone).toEpochSecond()
            }
        }
        return null
    }

    private val FITNOTES_DAY_FORMATTERS: List<DateTimeFormatter> = listOf(
        DateTimeFormatter.ofPattern("dd/MM/yyyy", Locale.ENGLISH),
        DateTimeFormatter.ofPattern("dd-MM-yyyy", Locale.ENGLISH),
        DateTimeFormatter.ofPattern("yyyy-MM-dd", Locale.ENGLISH),
    )

    // MARK: - Liftosaur JSON

    /** Parse a Liftosaur JSON export into one session per history record. */
    internal fun parseLiftosaur(text: String): Result {
        val history: JSONArray = locateHistory(text) ?: return Result(emptyList(), 0, null, null)
        val sessions = ArrayList<Session>(history.length())
        var skipped = 0
        for (i in 0 until history.length()) {
            val record = history.optJSONObject(i)
            if (record == null) { skipped++; continue }
            val s = liftosaurSession(record)
            if (s != null) sessions.add(s) else skipped++
        }
        return finish(sessions, skipped)
    }

    /** Dig the `history` array out of a Liftosaur export, tolerating a couple of wrapper shapes. */
    private fun locateHistory(text: String): JSONArray? {
        val trimmed = text.trim()
        if (trimmed.startsWith("[")) return runCatching { JSONArray(trimmed) }.getOrNull()
        val obj = runCatching { JSONObject(trimmed) }.getOrNull() ?: return null
        obj.optJSONArray("history")?.let { return it }
        obj.optJSONObject("storage")?.optJSONArray("history")?.let { return it }
        return null
    }

    private fun liftosaurSession(record: JSONObject): Session? {
        val start = liftosaurDate(record.opt("startTime") ?: record.opt("date") ?: record.opt("ts"))
            ?: return null
        val end = liftosaurDate(record.opt("endTime")) ?: start

        var volume = 0.0
        var sets = 0
        var reps = 0
        var top: Double? = null
        var exercises = 0

        val entries = record.optJSONArray("entries") ?: JSONArray()
        for (e in 0 until entries.length()) {
            val entry = entries.optJSONObject(e) ?: continue
            exercises++
            val entryUnit = entry.optString("unit", "").lowercase().ifEmpty { null }
            val setList = entry.optJSONArray("sets") ?: continue
            for (s in 0 until setList.length()) {
                val set = setList.optJSONObject(s) ?: continue
                // A logged set has completed reps; templates with only planned `reps` are skipped.
                val r = if (set.has("completedReps")) liftosaurInt(set.opt("completedReps")) else null
                if (r == null || r <= 0) continue
                sets++
                reps += r
                val w = liftosaurWeightKg(set, entryUnit)
                if (w != null && w > 0) {
                    top = maxOf(top ?: 0.0, w)
                    volume += w * r
                }
            }
        }

        if (sets == 0) return null
        return Session(
            startTs = start,
            endTs = if (end >= start) end else start,
            volumeLoadKg = volume,
            setCount = sets,
            exerciseCount = exercises,
            totalReps = reps,
            topSetKg = top,
            title = record.optString("programName", "").ifEmpty { record.optString("dayName", "").ifEmpty { null } },
        )
    }

    /**
     * Resolve a Liftosaur set's weight to kilograms. The weight may be a bare number or an object
     * `{ "value": 100, "unit": "lb" }`; `lb` converts, everything else (kg / blank) is taken as kg.
     */
    private fun liftosaurWeightKg(set: JSONObject, entryUnit: String?): Double? {
        val raw = if (set.has("weight")) set.opt("weight") else set.opt("weightValue")
        if (raw is JSONObject) {
            val v = jsonDouble(raw.opt("value")) ?: return null
            val unit = raw.optString("unit", "").lowercase().ifEmpty { entryUnit }
            return if (unit == "lb" || unit == "lbs") v * LB_TO_KG else v
        }
        val v = jsonDouble(raw) ?: return null
        return if (entryUnit == "lb" || entryUnit == "lbs") v * LB_TO_KG else v
    }

    // MARK: - JSON scalar coercion

    /**
     * A JSON number arrives as a [Number] or a quoted string depending on the encoder. Accept both
     * and reject anything else, so a nulled weight stays absent rather than becoming zero volume.
     * Shared by the Liftosaur, Hevy CSV and Hevy API lanes.
     */
    internal fun jsonDouble(any: Any?): Double? = when (any) {
        is Number -> any.toDouble()
        is String -> any.toDoubleOrNull()
        else -> null
    }?.takeIf { it.isFinite() }   // reject NaN/inf (e.g. "1e9999") rather than carry garbage downstream

    private fun liftosaurInt(any: Any?): Int? = when (any) {
        is Number -> safeInt(any.toDouble())
        is String -> any.toIntOrNull() ?: any.toDoubleOrNull()?.let { safeInt(it) }
        else -> null
    }

    /**
     * Finite + Int-range checked Double→Int conversion (parity with Swift's `safeInt`). Kotlin's
     * `Double.toInt()` SATURATES non-finite/out-of-range values (NaN→0, +inf→Int.MAX_VALUE) and so
     * would silently store garbage from a crafted import; return null instead so the set is dropped
     * and skipped, agreeing with the Swift importer's drop-and-skip.
     */
    private fun safeInt(d: Double): Int? =
        if (d.isFinite() && d >= -9e18 && d <= 9e18) d.toInt() else null

    /**
     * Liftosaur timestamps are epoch milliseconds (number or numeric string); a plain ISO string is
     * tolerated as a fallback. A 13-digit value is ms, a 10-digit value is seconds.
     */
    private fun liftosaurDate(any: Any?): Long? {
        val ms = jsonDouble(any)
        if (ms != null && ms > 0) {
            return if (ms > 1_000_000_000_000.0) (ms / 1000).toLong() else ms.toLong()
        }
        // Rare ISO-string fallback: an embedded offset wins; a zoneless string falls back to the
        // device zone (Liftosaur's primary path is absolute epoch ms, so this is an edge case).
        if (any is String) return parseEpochSeconds(any, ZoneId.systemDefault())
        return null
    }

    // MARK: - Shared helpers

    private val HEVY_FORMATTERS: List<DateTimeFormatter> = listOf(
        // Hevy exports an English "d MMM yyyy, HH:mm" form (e.g. "12 Jun 2026, 18:30").
        DateTimeFormatter.ofPattern("d MMM yyyy, HH:mm", Locale.ENGLISH),
        DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss", Locale.ENGLISH),
        DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm", Locale.ENGLISH),
        DateTimeFormatter.ofPattern("yyyy/MM/dd HH:mm:ss", Locale.ENGLISH),
        DateTimeFormatter.ofPattern("MM/dd/yyyy HH:mm:ss", Locale.ENGLISH),
    )

    /**
     * Parse a lifting date string into UTC epoch seconds, interpreting it in [zone].
     *
     * A timestamp carrying its own ISO-8601 offset ("…Z" / "…+01:00") is authoritative and ignores
     * [zone]. Everything else — Hevy's English "d MMM yyyy, HH:mm" and plain "yyyy-MM-dd HH:mm:ss"
     * forms — is **zoneless local wall-clock**, so it is resolved against [zone] (the device timezone),
     * not UTC (#649). `atZone` is DST-correct, unlike a fixed offset.
     */
    internal fun parseEpochSeconds(raw: String, zone: ZoneId): Long? {
        val t = raw.trim()
        if (t.isEmpty()) return null
        // ISO-8601 with an embedded offset wins and is NOT shifted by the device zone.
        WhoopTime.parseIsoWithOffsetEpochSeconds(t)?.let { return it }
        // Zoneless wall-clock → interpret in the device timezone.
        for (fmt in HEVY_FORMATTERS) {
            runCatching {
                return java.time.LocalDateTime.parse(t, fmt).atZone(zone).toEpochSecond()
            }
        }
        return null
    }

    /**
     * Bound a rep count before narrowing to Int. Kotlin's `Double.toInt()` SATURATES a non-finite or
     * out-of-range value (NaN to 0, +inf to MAX_VALUE) and would store garbage; Swift's `Int(_:)`
     * traps outright. Both Hevy lanes route through this so they cannot drift apart, and so a
     * `{"reps": 1e9999}` in a response body is skipped on both platforms.
     */
    private fun boundedReps(d: Double?): Int? =
        if (d != null && d.isFinite() && d >= 0 && d < 1e6) d.toInt() else null

    /**
     * Finish a Hevy parse from its accumulators. A workout whose sets all folded away (an all
     * warm-up session) yields no [Session] and counts as SKIPPED, matching the Swift lane, which is
     * why this takes accumulators rather than the sessions they produce.
     */
    private fun finishHevy(accs: List<HevyAcc>, skipped: Int): Result {
        val sessions = accs.mapNotNull { it.toSession() }
        return finish(sessions, skipped + (accs.size - sessions.size))
    }

    /** Build the result: sort sessions oldest-first and compute the day span. */
    private fun finish(sessions: List<Session>, skipped: Int): Result {
        val sorted = sessions.sortedBy { it.startTs }
        fun day(ts: Long): String =
            Instant.ofEpochSecond(ts).atOffset(ZoneOffset.UTC).toLocalDate().toString()
        return Result(
            sessions = sorted,
            skipped = skipped,
            firstDay = sorted.firstOrNull()?.let { day(it.startTs) },
            lastDay = sorted.lastOrNull()?.let { day(it.startTs) },
        )
    }

    /** Group an integer-kg figure with thousands separators (e.g. 12400 → "12,400"). */
    internal fun groupedKg(kg: Double): String =
        NumberFormat.getIntegerInstance(Locale.US).format(Math.round(kg))
}

// MARK: - Stream helper (file-private; the twin in NutritionCsvImporter.kt is not visible here)

