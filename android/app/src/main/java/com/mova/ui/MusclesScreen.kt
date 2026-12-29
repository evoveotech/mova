package com.mova.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.mova.R
import com.mova.analytics.LiftMetrics
import com.mova.data.LiftBodyMap
import com.mova.data.LiftBodySide
import com.mova.data.LiftMuscle
import com.mova.data.WhoopDatabase
import com.mova.ingest.MuscleWork
import java.util.Locale

// MARK: - Muscles (spec 034)
//
// Where the user's recent lifting went, drawn onto a body figure — the muscle-map view
// popularised by lifting trackers, rebuilt on MOVA's own numbers. Reached from Health's
// "Records & sources" section; the iOS twin is `Strand/Screens/MusclesView.swift` pushed
// inside the Health tab's stack.
//
// HONEST NUMBERS ONLY, per the LiftMetrics contract — every figure is arithmetic the user
// can redo from their own log, and `MuscleWork.summarize` (the Swift⇄Kotlin twin) is the
// single place that arithmetic lives:
//
//   Balance  — each muscle's share of credited sets over the last 28 days ("N% of recent work").
//   Fatigue  — this week's sets per muscle against the research floor of ~4 sets/week (the
//              honest version of a "fatigue" tab: how much each muscle did, not a
//              recovered-ness score we cannot support).
//   Strength — best estimated 1RM per muscle over 28 days, Epley, primary movers only.

private enum class MuscleLens(val labelRes: Int) {
    BALANCE(R.string.muscles_lens_balance),
    FATIGUE(R.string.muscles_lens_fatigue),
    STRENGTH(R.string.muscles_lens_strength),
}

private const val BALANCE_WINDOW_DAYS = 28
private const val FATIGUE_WINDOW_DAYS = 7

/** The figure's aspect, matching the shape table's intent (~1 wide : 2.1 tall). */
private const val FIGURE_ASPECT = 1f / 2.1f

private fun LiftSetEntityRow(entity: com.mova.data.LiftSetEntity): LiftMetrics.Row =
    LiftMetrics.Row(
        ord = entity.ord,
        exercise = entity.exercise,
        isWarmup = entity.isWarmup,
        weightKg = entity.weightKg,
        reps = entity.reps,
        rpe = entity.rpe,
        primaryMuscle = LiftMuscle.fromRaw(entity.primaryMuscle),
        secondaryMuscles = LiftMuscle.decodeList(entity.secondaryMuscles),
    )

/** `LiftFormat.trim` twin: a count with up to two decimals and no trailing noise ("3", "3.5"). */
private fun trimCount(v: Double): String {
    val rounded = Math.round(v * 100.0) / 100.0
    if (rounded == Math.rint(rounded)) return rounded.toLong().toString()
    var text = String.format(Locale.US, "%.2f", rounded)
    while (text.endsWith("0")) text = text.dropLast(1)
    if (text.endsWith(".")) text = text.dropLast(1)
    return text
}

@Composable
fun MusclesScreen() {
    val uiContext = LocalContext.current
    val context = uiContext.applicationContext
    val db = remember(context) { WhoopDatabase.get(context) }
    val system = remember(context) { UnitPrefs.system(context) }

    var lens by rememberSaveable { mutableStateOf(MuscleLens.BALANCE) }
    var side by rememberSaveable { mutableStateOf(LiftBodySide.front) }
    var month by remember { mutableStateOf<MuscleWork.Summary?>(null) }
    var week by remember { mutableStateOf<MuscleWork.Summary?>(null) }
    var loaded by remember { mutableStateOf(false) }

    LaunchedEffect(db) {
        val now = System.currentTimeMillis() / 1000L
        val dao = db.muscleMapDao()
        month = MuscleWork.summarize(
            dao.windowSets(now - BALANCE_WINDOW_DAYS * 86_400L, now).map(::LiftSetEntityRow))
        week = MuscleWork.summarize(
            dao.windowSets(now - FATIGUE_WINDOW_DAYS * 86_400L, now).map(::LiftSetEntityRow))
        loaded = true
    }

    val summary = if (lens == MuscleLens.FATIGUE) week else month
    val windowDays = if (lens == MuscleLens.FATIGUE) FATIGUE_WINDOW_DAYS else BALANCE_WINDOW_DAYS

    LazyScreenScaffold(
        title = uiString(R.string.muscles_title),
        subtitle = uiString(R.string.muscles_subtitle),
    ) {
        item {
            SegmentedPillControl(
                items = MuscleLens.entries.toList(),
                selection = lens,
                label = { uiString(it.labelRes) },
                onSelect = { lens = it },
            )
        }
        item {
            MovaCard {
                Column(verticalArrangement = Arrangement.spacedBy(Metrics.space8)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SegmentedPillControl(
                            items = LiftBodySide.entries.toList(),
                            selection = side,
                            label = {
                                uiString(if (it == LiftBodySide.front)
                                    R.string.muscles_side_front else R.string.muscles_side_back)
                            },
                            onSelect = { side = it },
                        )
                        Spacer(Modifier.weight(1f))
                        Text(
                            uiString(if (windowDays == 7) R.string.muscles_last_7_days
                                     else R.string.muscles_last_28_days),
                            style = MovaType.caption,
                            color = Palette.textTertiary,
                        )
                    }
                    Box(
                        modifier = Modifier.fillMaxWidth(),
                        contentAlignment = Alignment.Center,
                    ) {
                        MuscleFigure(
                            side = side,
                            intensity = { m -> muscleIntensity(lens, summary, m) },
                            modifier = Modifier
                                .widthIn(max = 260.dp)
                                .fillMaxWidth()
                                .aspectRatio(FIGURE_ASPECT)
                                .semantics {
                                    contentDescription = uiString(R.string.muscles_body_map)
                                },
                        )
                    }
                    summary?.let {
                        Text(
                            uiString(
                                R.string.muscles_coverage,
                                it.mappedSets, it.sets, it.ratedSets,
                            ),
                            style = MovaType.caption,
                            color = Palette.textSecondary,
                        )
                    }
                    Text(
                        uiString(R.string.muscles_estimated_note),
                        style = MovaType.caption,
                        color = Palette.textTertiary,
                    )
                }
            }
        }
        item {
            when {
                loaded && (summary?.sets ?: 0) == 0 -> {
                    MovaCard {
                        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space8)) {
                            Text(
                                uiString(R.string.muscles_empty_title),
                                style = MovaType.headline,
                                color = Palette.textPrimary,
                            )
                            Text(
                                uiString(R.string.muscles_empty_body),
                                style = MovaType.body,
                                color = Palette.textSecondary,
                            )
                        }
                    }
                }
                else -> MuscleList(lens = lens, summary = summary, system = system)
            }
        }
    }
}

/** How lit a muscle is on the figure right now — 0 base colour … 1 full hue. Twin of
 *  `MusclesView.intensity`. */
private fun muscleIntensity(lens: MuscleLens, summary: MuscleWork.Summary?, muscle: LiftMuscle): Double {
    val s = summary ?: return 0.0
    return when (lens) {
        MuscleLens.BALANCE -> {
            val top = s.credited.values.maxOrNull() ?: 0.0
            if (top > 0) ((s.credited[muscle] ?: 0.0) / top).coerceAtMost(1.0) else 0.0
        }
        MuscleLens.FATIGUE ->
            ((s.credited[muscle] ?: 0.0) / LiftMetrics.ReferenceDose.hypertrophyMinimumSetsPerWeek)
                .coerceAtMost(1.0)
        MuscleLens.STRENGTH -> {
            val top = s.bestOneRepMaxKg.values.maxOrNull() ?: 0.0
            if (top > 0) ((s.bestOneRepMaxKg[muscle] ?: 0.0) / top).coerceAtMost(1.0) else 0.0
        }
    }
}

private data class MuscleLine(val muscle: LiftMuscle, val value: String, val rank: Double)

/** The per-muscle rows under the figure, sorted by the lens's value, declaration order
 *  breaking ties — identical to `MusclesView.lines`. */
@Composable
private fun MuscleList(lens: MuscleLens, summary: MuscleWork.Summary?, system: UnitSystem) {
    val s = summary
    if (s == null || s.sets == 0) return
    val order = LiftMuscle.entries.withIndex().associate { (i, m) -> m to i }
    val lines: List<MuscleLine> = when (lens) {
        MuscleLens.BALANCE -> {
            val total = s.credited.values.sum()
            if (total <= 0) return
            s.credited.map { (m, v) ->
                val pct = Math.round(v / total * 100).toInt()
                MuscleLine(m, uiString(R.string.muscles_pct_of_work, pct), v)
            }
        }
        MuscleLens.FATIGUE ->
            s.credited.map { (m, v) ->
                MuscleLine(m, uiString(R.string.muscles_sets_this_week, trimCount(v)), v)
            }
        MuscleLens.STRENGTH ->
            s.bestOneRepMaxKg.map { (m, v) ->
                MuscleLine(m, uiString(R.string.muscles_est_1rm,
                    UnitFormatter.massFromKilograms(v, system)), v)
            }
    }.sortedWith(compareByDescending<MuscleLine> { it.rank }
        .thenBy { order[it.muscle] ?: 0 })
    if (lines.isEmpty()) return

    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        for (line in lines) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(Metrics.cornerSm))
                    .background(
                        Palette.effortColor.copy(
                            alpha = 0.10f + 0.22f * muscleIntensity(lens, s, line.muscle).toFloat()))
                    .padding(horizontal = Metrics.space16, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    uiString(liftMuscleLabel(line.muscle)),
                    style = MovaType.subhead,
                    color = Palette.textPrimary,
                    modifier = Modifier.weight(1f),
                )
                Spacer(Modifier.width(Metrics.space8))
                Text(
                    line.value,
                    style = MovaType.subhead,
                    color = Palette.textSecondary,
                )
            }
        }
    }
}

/** The segmented body, drawn from `LiftBodyMap`'s normalised shape table — the same numbers
 *  the SwiftUI `Canvas` reads in `MuscleFigure`, so the two figures agree on every pixel's
 *  intent. An unlit muscle draws in the base colour; intensity sweeps the effort hue's
 *  opacity 0→1. A shape off the centre line draws twice, mirrored about x = 0.5 with its
 *  rotation negated — the table's contract. */
@Composable
private fun MuscleFigure(
    side: LiftBodySide,
    intensity: (LiftMuscle) -> Double,
    modifier: Modifier = Modifier,
) {
    val base = Palette.textTertiary.copy(alpha = 0.28f)
    val tint = Palette.effortColor
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        for (region in LiftBodyMap.regions(side)) {
            val s = region.shape
            val heat = region.muscle?.let(intensity)?.toFloat() ?: 0f
            // dx > 0: draw mirrored about x = 0.5 with the rotation negated on the right half.
            val placements = if (s.dx == 0.0) {
                listOf(0.5 to s.rot)
            } else {
                listOf(0.5 - s.dx to s.rot, 0.5 + s.dx to -s.rot)
            }
            for ((cx, rot) in placements) {
                val rectW = s.rx * 2 * w
                val rectH = s.ry * 2 * h
                val left = (cx - s.rx) * w
                val top = (s.cy - s.ry) * h
                val pivot = Offset((left + rectW / 2).toFloat(), (top + rectH / 2).toFloat())
                // `rot` is degrees counter-clockwise on screen; Compose rotates clockwise-positive.
                rotate(degrees = (-rot).toFloat(), pivot = pivot) {
                    drawOval(base, Offset(left.toFloat(), top.toFloat()),
                             Size(rectW.toFloat(), rectH.toFloat()))
                    if (heat > 0f) {
                        drawOval(tint.copy(alpha = heat), Offset(left.toFloat(), top.toFloat()),
                                 Size(rectW.toFloat(), rectH.toFloat()))
                    }
                }
            }
        }
    }
}
