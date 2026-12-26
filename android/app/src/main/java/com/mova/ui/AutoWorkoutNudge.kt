package com.mova.ui

import android.content.Context
import com.mova.analytics.AutoWorkoutDetector
import com.mova.analytics.CoarseWorkoutClass
import com.mova.analytics.WorkoutTypeClassifier
import com.mova.analytics.WorkoutTypeFeatureExtractor
import com.mova.data.DailyMetric
import com.mova.data.GravitySample
import com.mova.data.HrSample
import com.mova.data.StepSample
import com.mova.data.WorkoutRow
import com.mova.ingest.ActivityFileImporter
import com.mova.ingest.LiftingImporter
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * AutoWorkoutNudge — the spec-023 auto-detect pipeline (scan → review shelf → Auto commit).
 *
 * The proactive "Looks like a workout" Today card is RETIRED (FR-06): detection now surfaces only as
 * the Workouts "Last 24 hours" review shelf ([autoDetectReviewItems]) and, when the user opts in to
 * AUTO mode, silent classified commits ([processAutoWorkouts]).
 *
 * [autoDetectScan] is DERIVED, never stored: every input (HR / gravity / step samples, sleep sessions,
 * workout rows, dismissal spans) is durable, so a kill-and-relaunch shows the same shelf with no
 * resync. Evidence guard (FR-09/10): samples taken during a sleep block — or in the first
 * [WAKE_GUARD_SEC] after it — can't form a bout, and two bouts can never merge across a night.
 * The gravity union feeds the detector's motion-corroboration gate, so elevated HR without movement
 * drops out.
 *
 * Android twin of the Swift `Repository.autoDetectScan` / `autoDetectReviewItems` /
 * `processAutoWorkouts` block.
 */

/** The day-bucket a review caption renders (today / yesterday / an explicit date). */
internal sealed interface AutoWorkoutDay {
    data object Today : AutoWorkoutDay
    data object Yesterday : AutoWorkoutDay
    data class OnDate(val epochSec: Long) : AutoWorkoutDay
}

internal fun autoWorkoutDay(epochSec: Long): AutoWorkoutDay {
    val zone = ZoneId.systemDefault()
    val day = Instant.ofEpochSecond(epochSec).atZone(zone).toLocalDate()
    val today = LocalDate.now(zone)
    return when (day) {
        today -> AutoWorkoutDay.Today
        today.minusDays(1) -> AutoWorkoutDay.Yesterday
        else -> AutoWorkoutDay.OnDate(epochSec)
    }
}

/** Days of HR history the scan covers — matches the iOS `autoDetectScan(daysBack: 2)`. */
private const val AUTO_DETECT_DAYS_BACK = 2L

/** Review-shelf expiry (FR-12): saveable for 24 h measured from the activity's END. */
internal const val AUTO_DETECT_REVIEW_WINDOW_SEC = 86_400L

/** HR taken during a sleep block — or this many seconds after it — is never detection evidence. */
private const val WAKE_GUARD_SEC = 1_800L

/** Confidence floor for Auto-mode silent saves; below it (or an abstain) the bout stays in review. */
internal const val AUTO_SAVE_MIN_CONFIDENCE = 0.6

/** One scan's output: surviving bouts + the raw streams a caller needs to classify a bout. */
internal data class AutoDetectScan(
    val bouts: List<AutoWorkoutDetector.DetectedWorkout>,
    val hr: List<HrSample>,
    val gravity: List<GravitySample>,
    val steps: List<StepSample>,
    val restingHr: Int?,
)

/** Coarse-class → stored catalogue sport for an Auto save. `other` → null: an unnamed bout goes to
 *  review, never a wrong label. Swift twin: `Repository.autoDetectSport(for:)`. */
internal fun autoDetectSport(cls: CoarseWorkoutClass): String? = when (cls) {
    CoarseWorkoutClass.WALK -> "Walking"
    CoarseWorkoutClass.RUN -> "Running"
    CoarseWorkoutClass.STRENGTH -> "Strength"
    CoarseWorkoutClass.CYCLE -> "Cycling"
    CoarseWorkoutClass.SKI -> "Skiing"
    CoarseWorkoutClass.OTHER -> null
}

/**
 * Compose the same saved-workout source set the Workouts screen/Swift `workoutRows()` expose, then apply
 * the shared cross-source duplicate collapse once. The WHOOP arguments are already natural-key-deduped by
 * [com.mova.data.WhoopRepository.workoutsUnion] / `detectedWorkoutsUnion`; this final pass collapses a
 * physical activity mirrored by another provider without hiding distinct sessions.
 */
internal fun mergeAutoDetectSavedRows(
    whoopRows: List<WorkoutRow>,
    computedRows: List<WorkoutRow>,
    appleRows: List<WorkoutRow>,
    healthConnectRows: List<WorkoutRow>,
    liftingRows: List<WorkoutRow>,
    activityFileRows: List<WorkoutRow>,
): List<WorkoutRow> = WorkoutEditing.dedupCrossSource(
    whoopRows + computedRows + appleRows + healthConnectRows + liftingRows + activityFileRows,
)

/**
 * Read the persisted streams and return EVERY surviving detected bout (newest start first) plus the
 * raw streams needed to classify one. Pure read — never writes. Returns empties when detection is OFF.
 */
internal suspend fun autoDetectScan(
    viewModel: AppViewModel,
    context: Context,
    nowSec: Long = System.currentTimeMillis() / 1000L,
): AutoDetectScan {
    if (MovaPrefs.autoWorkoutMode(context) == MovaPrefs.AUTO_WORKOUT_MODE_OFF) {
        return AutoDetectScan(emptyList(), emptyList(), emptyList(), emptyList(), null)
    }
    val fromSec = nowSec - AUTO_DETECT_DAYS_BACK * 86_400L
    val repo = viewModel.repo

    // #767/#717: read HR over the ACTIVE-strap UNION, not the hardcoded "my-whoop" id. A live-BLE strap
    // banks its raw under its OWN fresh id ("whoop-<uuid>", #908), so a read pinned to "my-whoop" finds
    // NOTHING and auto-detect goes silent — even though sleep/charge (which read the union) keep working.
    var hr = repo.hrSamplesUnion(viewModel.deviceId, fromSec, nowSec, limit = 200_000)
    if (hr.size < 2) return AutoDetectScan(emptyList(), emptyList(), emptyList(), emptyList(), null)

    // Resting HR: most recent nightly RHR in history, else the detector's own default (60). Same rule
    // the retired card applied over the Today days list, now read from the merged store directly.
    val restingHr = repo.daysMerged(viewModel.deviceId).lastOrNull { it.restingHr != null }?.restingHr

    // Sleep + post-wake evidence guard: subtract those spans from the HR evidence so a wake-up surge
    // can't form a bout and two bouts can't merge across a night. Subtraction (not span-exclusion) so
    // a bout that genuinely STARTS outside the guard still counts its qualifying tail. Swift twin:
    // the same block in Repository.autoDetectScan.
    val sleep = repo.allSleepSessionsUnion(viewModel.deviceId, days = (AUTO_DETECT_DAYS_BACK + 1).toInt())
    if (sleep.isNotEmpty()) {
        val guarded = ArrayList<Pair<Long, Long>>(sleep.size * 2)
        for (s in sleep) {
            guarded += s.effectiveStartTs to s.endTs
            guarded += s.endTs to (s.endTs + WAKE_GUARD_SEC)
        }
        hr = hr.filter { t -> guarded.none { t.ts >= it.first && t.ts < it.second } }
    }
    if (hr.size < 2) return AutoDetectScan(emptyList(), hr, emptyList(), emptyList(), restingHr)

    // Motion corroboration (the detector's gate) + the classifier's activity-tick input, read off the
    // same physiology unions the steps engine uses (active strap first, deduped by ts).
    val gravity = repo.gravitySamplesUnion(viewModel.deviceId, fromSec, nowSec, limit = 200_000)
    val steps = repo.stepSamplesUnion(viewModel.deviceId, fromSec, nowSec, limit = 200_000)

    // Exclude EVERY already-saved workout window (any source — strap, manual, imported, detected,
    // MOVA-auto): the saved row IS the proof the bout is handled. The cross-source collapse mirrors
    // Swift `workoutRows()` and adds Android's Health Connect lane.
    val savedRows = mergeAutoDetectSavedRows(
        whoopRows = repo.workoutsUnion(viewModel.deviceId, fromSec, nowSec),
        computedRows = repo.detectedWorkoutsUnion(viewModel.deviceId, fromSec, nowSec),
        appleRows = repo.workouts("apple-health", fromSec, nowSec),
        healthConnectRows = repo.workouts("health-connect", fromSec, nowSec),
        liftingRows = repo.workouts(LiftingImporter.SOURCE_ID, fromSec, nowSec),
        activityFileRows = repo.workouts(ActivityFileImporter.SOURCE_ID, fromSec, nowSec),
    )
    val saved = savedRows.map { it.startTs to it.endTs }

    val candidates = AutoWorkoutDetector.detect(
        hr = hr,
        restingHR = restingHr,
        gravity = gravity,
        savedWorkouts = saved,
    )
    // Honor BOTH historic dismissal stores. Card tokens + legacy engine markers parse to spans and go
    // through the SAME half-open overlap predicate, so a drifted re-detection can never resurrect a
    // dismissed bout. Active and archived namespaces are read so a strap re-pair can't either.
    val legacyDismissed = AutoWorkoutPrefs.dismissed(context)
    val detectedDismissed = repo.dismissedDetectedUnion(viewModel.deviceId)
        .map { it.startTs to it.endTs }
        .distinct()
    val dismissedSpans = legacyDismissed.mapNotNull { AutoWorkoutPrefs.spanFromToken(it) } + detectedDismissed
    val bouts = candidates
        .filterNot { AutoWorkoutDetector.isSuppressed(it, dismissedSpans) }
        .sortedByDescending { it.startSec }
    return AutoDetectScan(bouts, hr, gravity, steps, restingHr)
}

/**
 * The review shelf's contents (FR-11): every surviving bout whose END is still inside the rolling
 * 24-hour save window. In AUTO mode the confident bouts are committed first ([processAutoWorkouts]),
 * so what remains here is exactly the uncertain remainder.
 */
internal suspend fun autoDetectReviewItems(
    viewModel: AppViewModel,
    context: Context,
    nowSec: Long = System.currentTimeMillis() / 1000L,
): List<AutoWorkoutDetector.DetectedWorkout> {
    if (MovaPrefs.autoWorkoutMode(context) == MovaPrefs.AUTO_WORKOUT_MODE_AUTO) {
        processAutoWorkouts(viewModel, context, nowSec)
    }
    return autoDetectScan(viewModel, context, nowSec).bouts
        .filter { it.endSec + AUTO_DETECT_REVIEW_WINDOW_SEC > nowSec }
}

/**
 * AUTO mode's silent commit (FR-16/17): for every surviving bout that STARTED at or after the consent
 * timestamp and already ENDED, extract features and let the heuristic name it. A confident,
 * non-abstain prediction is written once as a `mova-auto` row under its catalogue sport; anything else
 * is left for the review shelf. Idempotent — a committed bout overlaps a saved row and so never scans
 * back in. Called from the re-score pipeline (post-sync, independent of any screen) and lazily by the
 * review shelf.
 */
internal suspend fun processAutoWorkouts(
    viewModel: AppViewModel,
    context: Context,
    nowSec: Long = System.currentTimeMillis() / 1000L,
) {
    if (MovaPrefs.autoWorkoutMode(context) != MovaPrefs.AUTO_WORKOUT_MODE_AUTO) return
    val since = MovaPrefs.autoWorkoutAutoSinceSec(context)
    val scan = autoDetectScan(viewModel, context, nowSec)
    for (bout in scan.bouts) {
        if (bout.startSec < since || bout.endSec > nowSec) continue
        val features = WorkoutTypeFeatureExtractor.extract(
            hr = scan.hr, gravity = scan.gravity, steps = scan.steps,
            start = bout.startSec, end = bout.endSec,
            restingHR = scan.restingHr?.toDouble(),
        ) ?: continue
        val prediction = WorkoutTypeClassifier.classify(features)
        if (prediction.confidence < AUTO_SAVE_MIN_CONFIDENCE) continue
        val sport = autoDetectSport(prediction.predictedClass) ?: continue
        val durMin = ((bout.endSec - bout.startSec) / 60L).toInt().coerceAtLeast(1)
        val row = WorkoutEditing.buildManualRow(
            deviceId = viewModel.deviceId,
            startSeconds = bout.startSec,
            durationMin = durMin,
            sport = sport,
            avgHr = bout.avgBpm,
            energyKcal = null,
        )?.copy(source = WorkoutEditing.MOVA_AUTO_SOURCE) ?: continue
        viewModel.saveManualWorkout(row)
    }
}
