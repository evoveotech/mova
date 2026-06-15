package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.pager.PageSize
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.analytics.HrZones
import com.noop.analytics.RouteMath
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.floor
import kotlin.math.roundToInt

/**
 * Live workout mode (#238) — the in-exercise screen. GPS workouts use a compact 2-page layout sized
 * to a single viewport per page so the user can swipe vertically between live and total stats with
 * minimal interaction. Non-GPS workouts keep the original single-page read-out.
 */
@Composable
fun LiveWorkoutScreen(vm: AppViewModel, onClose: () -> Unit) {
    val context = LocalContext.current
    val view = LocalView.current
    val profile = remember { ProfileStore.from(context.applicationContext) }
    val effortScale = UnitPrefs.effortScale(context)
    val unitSystem = UnitPrefs.system(context)
    val bpm by vm.bpm.collectAsStateWithLifecycle()
    val activeWorkout by vm.activeWorkout.collectAsStateWithLifecycle()
    val completedSummary by vm.completedWorkoutSummary.collectAsStateWithLifecycle()

    DisposableEffect(Unit) {
        vm.requestRealtimeHr()
        val priorKeepScreenOn = view.keepScreenOn
        view.keepScreenOn = true
        onDispose {
            view.keepScreenOn = priorKeepScreenOn
            vm.releaseRealtimeHr()
        }
    }

    val w = activeWorkout
    LaunchedEffect(w == null, completedSummary == null) {
        if (w == null && completedSummary == null) onClose()
    }
    if (w == null && completedSummary == null) return

    val summary = completedSummary
    if (summary != null && w == null) {
        WorkoutSummaryScreen(
            summary = summary,
            unitSystem = unitSystem,
            onDone = {
                vm.clearCompletedWorkoutSummary()
                onClose()
            },
        )
        return
    }

    if (w == null) return

    val zoneSet = remember(profile.hrMax) { HrZones.zones(maxHR = profile.hrMax.toDouble()) }
    val zone = bpm?.let { zoneSet.zoneNumber(it.toDouble()) } ?: 0

    var nowMs by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(w.startMs) {
        while (true) {
            nowMs = System.currentTimeMillis()
            delay(1000)
        }
    }
    val elapsedS = ((nowMs - w.startMs) / 1000).coerceAtLeast(0)

    if (w.gpsEnabled) {
        GpsWorkoutScreen(
            vm = vm,
            workout = w,
            bpm = bpm,
            zone = zone,
            elapsedS = elapsedS,
            unitSystem = unitSystem,
            onClose = onClose,
        )
    } else {
        ClassicWorkoutScreen(
            vm = vm,
            workout = w,
            bpm = bpm,
            zone = zone,
            zoneSet = zoneSet,
            elapsedS = elapsedS,
            effortScale = effortScale,
            onClose = onClose,
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GpsWorkoutScreen(
    vm: AppViewModel,
    workout: AppViewModel.ActiveWorkout,
    bpm: Int?,
    zone: Int,
    elapsedS: Long,
    unitSystem: UnitSystem,
    onClose: () -> Unit,
) {
    val pagerState = rememberPagerState(pageCount = { 2 })
    val scope = rememberCoroutineScope()
    var showEndConfirm by remember { mutableStateOf(false) }
    val splitNumber = floor(workout.distanceM / workout.splitDistanceM).toInt().coerceAtLeast(0) + 1

    Box(modifier = Modifier.fillMaxSize().background(Palette.surfaceBase)) {
        ScenicHeroBackground(modifier = Modifier.matchParentSize(), domain = DomainTheme.Effort)
        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 24.dp, vertical = 20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            WorkoutHeader(
                title = workout.sport.name,
                overline = "Recording workout",
                elapsedS = elapsedS,
            )

            Row(
                modifier = Modifier.weight(1f).fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                VerticalPager(
                    state = pagerState,
                    modifier = Modifier.weight(1f).fillMaxSize(),
                    pageSize = PageSize.Fill,
                ) { page ->
                    when (page) {
                        0 -> WorkoutInfoPage(
                            title = "Split $splitNumber",
                            subtitle = if (unitSystem == UnitSystem.IMPERIAL) "Current mile" else "Current kilometer",
                            primaryLabel = "Current heart rate",
                            primaryValue = bpm?.toString() ?: "—",
                            primaryUnit = "bpm",
                            primaryAccent = if (bpm != null) Palette.hrZoneColor(zone.coerceIn(1, 5).takeIf { zone >= 1 } ?: 3) else Palette.textPrimary,
                            secondaryLabel = "Current pace",
                            secondaryValue = livePace(workout.paceSecPerKm, unitSystem),
                            secondaryUnit = null,
                            tertiary = if (zone >= 1) "Zone $zone · ${zoneName(zone)}" else "Below Zone 1",
                            tertiaryAccent = if (zone >= 1) Palette.hrZoneColor(zone) else Palette.textSecondary,
                        )

                        else -> WorkoutInfoPage(
                            title = "Workout total",
                            subtitle = "Overall session",
                            primaryLabel = "Elapsed time",
                            primaryValue = digitalDuration(elapsedS),
                            primaryUnit = null,
                            primaryAccent = Palette.textPrimary,
                            secondaryLabel = "Total distance",
                            secondaryValue = UnitFormatter.distanceFromMeters(workout.distanceM, unitSystem),
                            secondaryUnit = null,
                            tertiary = if (workout.avgHr > 0) "Average heart rate ${workout.avgHr} bpm" else "Average heart rate —",
                            tertiaryAccent = if (workout.avgHr > 0) Palette.metricRose else Palette.textSecondary,
                        )
                    }
                }

                PageRail(
                    currentPage = pagerState.currentPage,
                    pageCount = 2,
                    onSelect = { page -> scope.launch { pagerState.animateScrollToPage(page) } },
                )
            }

            Button(
                onClick = { showEndConfirm = true },
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(vertical = 14.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = Palette.statusCritical,
                    contentColor = Palette.surfaceBase,
                ),
            ) { Text("End workout", style = NoopType.headline) }
        }
    }

    if (showEndConfirm) {
        AlertDialog(
            onDismissRequest = { showEndConfirm = false },
            title = { Text("End workout?") },
            text = { Text("This stops the current session and saves the workout.") },
            confirmButton = {
                Button(
                    onClick = {
                        showEndConfirm = false
                        vm.endWorkout()
                        if (!workout.gpsEnabled) onClose()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Palette.statusCritical,
                        contentColor = Palette.surfaceBase,
                    ),
                ) { Text("End session") }
            },
            dismissButton = {
                OutlinedButton(onClick = { showEndConfirm = false }) { Text("Continue") }
            },
        )
    }
}

@Composable
private fun WorkoutInfoPage(
    title: String,
    subtitle: String,
    primaryLabel: String,
    primaryValue: String,
    primaryUnit: String?,
    primaryAccent: androidx.compose.ui.graphics.Color,
    secondaryLabel: String,
    secondaryValue: String,
    secondaryUnit: String?,
    tertiary: String,
    tertiaryAccent: androidx.compose.ui.graphics.Color,
) {
    NoopCard(
        modifier = Modifier.fillMaxSize(),
        padding = 24.dp,
        tint = Palette.effortColor,
    ) {
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Overline(title, color = Palette.effortColor)
                Text(subtitle, style = NoopType.subhead, color = Palette.textSecondary)
            }

            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(primaryLabel, style = NoopType.footnote, color = Palette.textSecondary)
                Text(
                    primaryValue,
                    style = NoopType.number(76f),
                    color = primaryAccent,
                    textAlign = TextAlign.Center,
                )
                primaryUnit?.let {
                    Text(it, style = NoopType.subhead, color = Palette.textSecondary)
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                WorkoutMetricStrip(label = secondaryLabel, value = secondaryValue, unit = secondaryUnit)
                Text(
                    tertiary,
                    style = NoopType.captionNumber,
                    color = tertiaryAccent,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun WorkoutMetricStrip(label: String, value: String, unit: String?) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(Palette.surfaceInset.copy(alpha = 0.55f))
            .border(1.dp, Palette.hairline, RoundedCornerShape(12.dp))
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(label, style = NoopType.footnote, color = Palette.textSecondary)
            Text(value, style = NoopType.title2, color = Palette.textPrimary)
        }
        if (!unit.isNullOrBlank()) {
            Text(unit, style = NoopType.captionNumber, color = Palette.textTertiary)
        }
    }
}

@Composable
private fun PageRail(currentPage: Int, pageCount: Int, onSelect: (Int) -> Unit) {
    Column(
        modifier = Modifier.padding(vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        repeat(pageCount) { page ->
            val active = page == currentPage
            Box(
                modifier = Modifier
                    .size(width = 12.dp, height = if (active) 34.dp else 16.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(if (active) Palette.accent else Palette.surfaceInset)
                    .border(1.dp, if (active) Palette.accent else Palette.hairline, RoundedCornerShape(999.dp))
                    .clickable { onSelect(page) },
            )
        }
    }
}

@Composable
private fun ClassicWorkoutScreen(
    vm: AppViewModel,
    workout: AppViewModel.ActiveWorkout,
    bpm: Int?,
    zone: Int,
    zoneSet: com.noop.analytics.HrZoneSet,
    elapsedS: Long,
    effortScale: EffortScale,
    onClose: () -> Unit,
) {
    var showEndConfirm by remember { mutableStateOf(false) }

    Box(modifier = Modifier.fillMaxSize().background(Palette.surfaceBase)) {
        ScenicHeroBackground(modifier = Modifier.matchParentSize(), domain = DomainTheme.Effort)
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(28.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            WorkoutHeader(
                title = workout.sport.name,
                overline = "Recording workout",
                elapsedS = elapsedS,
            )
            HeroHeartRate(bpm = bpm, zone = zone)
            EffortGauge(liveStrain = workout.liveStrain, effortScale = effortScale)
            ZoneRail(zone = zone, zoneSet = zoneSet)
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = "Avg",
                    value = if (workout.avgHr > 0) "${workout.avgHr}" else "—",
                    accent = if (workout.avgHr > 0) Palette.metricRose else Palette.textPrimary,
                )
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = "Peak",
                    value = if (workout.peakHr > 0) "${workout.peakHr}" else "—",
                    accent = if (workout.peakHr > 0) Palette.metricRose else Palette.textPrimary,
                )
                StatTile(
                    modifier = Modifier.weight(1f),
                    label = "Effort",
                    value = UnitFormatter.effortDisplay(workout.liveStrain, effortScale),
                    accent = Palette.strainColor(workout.liveStrain),
                )
            }
            Spacer(Modifier.weight(1f))
            Button(
                onClick = { showEndConfirm = true },
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(vertical = 14.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = Palette.statusCritical,
                    contentColor = Palette.surfaceBase,
                ),
            ) { Text("End workout", style = NoopType.headline) }
        }
    }

    if (showEndConfirm) {
        AlertDialog(
            onDismissRequest = { showEndConfirm = false },
            title = { Text("End workout?") },
            text = { Text("This stops the current session and saves the workout.") },
            confirmButton = {
                Button(
                    onClick = {
                        showEndConfirm = false
                        vm.endWorkout()
                        onClose()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Palette.statusCritical,
                        contentColor = Palette.surfaceBase,
                    ),
                ) { Text("End session") }
            },
            dismissButton = {
                OutlinedButton(onClick = { showEndConfirm = false }) { Text("Continue") }
            },
        )
    }
}

@Composable
private fun WorkoutHeader(title: String, overline: String, elapsedS: Long) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Overline(overline, color = Palette.effortColor)
            Text(title, style = NoopType.title1, color = Palette.textPrimary)
        }
        Text(
            digitalDuration(elapsedS),
            style = NoopType.number(34f),
            color = Palette.textPrimary,
        )
    }
}

@Composable
private fun EffortGauge(liveStrain: Double, effortScale: EffortScale) {
    NoopCard(padding = 18.dp, tint = Palette.effortColor) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Overline("Effort building", color = Palette.effortColor)
            StrainGauge(
                strain = UnitFormatter.effortValue(liveStrain, effortScale),
                outOf = if (effortScale == EffortScale.WHOOP) 21.0 else 100.0,
                valueText = UnitFormatter.effortDisplay(liveStrain, effortScale),
                diameter = 150.dp,
                lineWidth = 14.dp,
            )
        }
    }
}

@Composable
private fun HeroHeartRate(bpm: Int?, zone: Int) {
    val tint = when {
        bpm == null -> Palette.textSecondary
        zone >= 1 -> Palette.hrZoneColor(zone)
        else -> Palette.effortColor
    }
    NoopCard(padding = 24.dp, tint = Palette.effortColor) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Overline("Heart rate")
            Box(contentAlignment = Alignment.Center) {
                Box(
                    modifier = Modifier
                        .size(132.dp)
                        .clip(CircleShape)
                        .background(tint.copy(alpha = if (bpm == null) 0f else 0.14f)),
                )
                Text(bpm?.toString() ?: "—", style = NoopType.number(80f), color = tint)
            }
            Text("bpm", style = NoopType.subhead, color = Palette.textSecondary)
            Text(
                if (zone >= 1) "Zone $zone · ${zoneName(zone)}" else "Below Zone 1",
                style = NoopType.captionNumber,
                color = tint,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun ZoneRail(zone: Int, zoneSet: com.noop.analytics.HrZoneSet) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Overline("HR zone")
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
            (1..5).forEach { z ->
                val active = z == zone
                val color = Palette.hrZoneColor(z)
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(if (active) 44.dp else 34.dp)
                        .background(
                            if (active) color else color.copy(alpha = 0.18f),
                            RoundedCornerShape(8.dp),
                        )
                        .border(
                            1.dp,
                            if (active) color else Palette.hairline,
                            RoundedCornerShape(8.dp),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        "Z$z",
                        style = NoopType.captionNumber,
                        color = if (active) Palette.surfaceBase else Palette.textTertiary,
                    )
                }
            }
        }
        val band = zoneSet.zones.firstOrNull { it.number == zone }
        Text(
            if (band != null)
                "Zone $zone: ${band.lower.toInt()}–${band.upper.toInt()} bpm (${(band.lowerPct * 100).toInt()}–${(band.upperPct * 100).toInt()}% max HR)"
            else "Warming up — keep moving to climb into Zone 1.",
            style = NoopType.footnote,
            color = Palette.textTertiary,
        )
    }
}

private fun zoneName(zone: Int): String = when (zone) {
    1 -> "Recovery"
    2 -> "Fat burn"
    3 -> "Aerobic"
    4 -> "Threshold"
    5 -> "Maximum"
    else -> ""
}

private fun digitalDuration(elapsedS: Long): String {
    val hours = elapsedS / 3600
    val minutes = (elapsedS % 3600) / 60
    val seconds = elapsedS % 60
    return if (hours > 0) {
        String.format("%d:%02d:%02d", hours, minutes, seconds)
    } else {
        String.format("%d:%02d", minutes, seconds)
    }
}

private fun livePace(secPerKm: Double?, system: UnitSystem): String {
    secPerKm ?: return "—"
    if (!secPerKm.isFinite() || secPerKm <= 0.0) return "—"
    val sec = if (system == UnitSystem.IMPERIAL) secPerKm / UnitFormatter.MILES_PER_KILOMETER else secPerKm
    val unit = if (system == UnitSystem.IMPERIAL) "/mi" else "/km"
    val total = sec.roundToInt().coerceAtLeast(0)
    val minutes = total / 60
    val seconds = total % 60
    return String.format("%d:%02d%s", minutes, seconds, unit)
}

@Composable
private fun WorkoutSummaryScreen(
    summary: AppViewModel.CompletedWorkoutSummary,
    unitSystem: UnitSystem,
    onDone: () -> Unit,
) {
    val row = summary.row
    val avgPace = if ((row.distanceM ?: 0.0) > 0.0 && (row.durationS ?: 0.0) > 0.0) {
        livePace((row.durationS ?: 0.0) / ((row.distanceM ?: 0.0) / 1000.0), unitSystem)
    } else {
        "—"
    }

    Box(modifier = Modifier.fillMaxSize().background(Palette.surfaceBase)) {
        ScenicHeroBackground(modifier = Modifier.matchParentSize(), domain = DomainTheme.Effort)
        Column(
            modifier = Modifier.fillMaxSize().padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Overline("Workout summary", color = Palette.effortColor)
                    Text(row.sport, style = NoopType.title1, color = Palette.textPrimary)
                }
                OutlinedButton(
                    onClick = onDone,
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.textPrimary),
                ) {
                    Text("Close", style = NoopType.captionNumber)
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                SummaryStatTile(
                    modifier = Modifier.weight(1f),
                    label = "Distance",
                    value = row.distanceM?.let { UnitFormatter.distanceFromMeters(it, unitSystem) } ?: "—",
                )
                SummaryStatTile(
                    modifier = Modifier.weight(1f),
                    label = "Duration",
                    value = digitalDuration((row.durationS ?: 0.0).roundToInt().toLong()),
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(Metrics.gap), modifier = Modifier.fillMaxWidth()) {
                SummaryStatTile(
                    modifier = Modifier.weight(1f),
                    label = "Avg HR",
                    value = row.avgHr?.let { "$it bpm" } ?: "—",
                )
                SummaryStatTile(
                    modifier = Modifier.weight(1f),
                    label = "Avg pace",
                    value = avgPace,
                )
            }

            RoutePreviewCard(route = summary.route)
            ZoneBreakdownCard(zoneSeconds = summary.zoneSeconds)

            if (summary.badges.isNotEmpty()) {
                NoopCard(padding = 18.dp, tint = Palette.effortColor) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Overline("New badges", color = Palette.effortColor)
                        summary.badges.forEach { badge ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(Palette.surfaceInset.copy(alpha = 0.55f))
                                    .border(1.dp, Palette.hairline, RoundedCornerShape(12.dp))
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(10.dp)
                                        .clip(CircleShape)
                                        .background(Palette.accent),
                                )
                                Column {
                                    Text(badge.title, style = NoopType.subhead, color = Palette.textPrimary)
                                    Text(badge.detail, style = NoopType.footnote, color = Palette.textTertiary)
                                }
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.weight(1f))

            Button(
                onClick = onDone,
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(vertical = 14.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = Palette.accent,
                    contentColor = Palette.surfaceBase,
                ),
            ) { Text("Done", style = NoopType.headline) }
        }
    }
}

@Composable
private fun SummaryStatTile(modifier: Modifier = Modifier, label: String, value: String) {
    NoopCard(modifier = modifier, padding = 18.dp, tint = Palette.effortColor) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(label, style = NoopType.footnote, color = Palette.textSecondary)
            Text(value, style = NoopType.title2, color = Palette.textPrimary)
        }
    }
}

@Composable
private fun RoutePreviewCard(route: List<com.noop.analytics.RouteMath.LatLng>) {
    NoopCard(padding = 18.dp, tint = Palette.effortColor) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Overline("Route preview", color = Palette.effortColor)
            Canvas(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(180.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Palette.surfaceInset.copy(alpha = 0.55f))
                    .border(1.dp, Palette.hairline, RoundedCornerShape(14.dp)),
            ) {
                val normalized = RouteMath.normalizeToBox(route, size.width, size.height, pad = 18f)
                if (normalized.size >= 2) {
                    val path = Path()
                    path.moveTo(normalized.first().first, normalized.first().second)
                    normalized.drop(1).forEach { point ->
                        path.lineTo(point.first, point.second)
                    }
                    drawPath(
                        path = path,
                        color = Palette.accent,
                        style = Stroke(width = 8f, cap = StrokeCap.Round),
                    )
                    drawCircle(
                        color = Palette.metricCyan,
                        radius = 10f,
                        center = Offset(normalized.first().first, normalized.first().second),
                    )
                    drawCircle(
                        color = Palette.statusCritical,
                        radius = 10f,
                        center = Offset(normalized.last().first, normalized.last().second),
                    )
                }
            }
        }
    }
}

@Composable
private fun ZoneBreakdownCard(zoneSeconds: List<Long>) {
    val total = zoneSeconds.sum().coerceAtLeast(1L).toFloat()
    NoopCard(padding = 18.dp, tint = Palette.effortColor) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Overline("Heart rate zones", color = Palette.effortColor)
            zoneSeconds.forEachIndexed { index, seconds ->
                val zone = index + 1
                val ratio = (seconds / total).coerceIn(0f, 1f)
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("Zone $zone", style = NoopType.captionNumber, color = Palette.textPrimary)
                        Spacer(Modifier.weight(1f))
                        Text(formatZoneDuration(seconds), style = NoopType.captionNumber, color = Palette.textTertiary)
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(12.dp)
                            .clip(RoundedCornerShape(999.dp))
                            .background(Palette.surfaceInset),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(ratio)
                                .height(12.dp)
                                .clip(RoundedCornerShape(999.dp))
                                .background(Palette.hrZoneColor(zone)),
                        )
                    }
                }
            }
        }
    }
}

private fun formatZoneDuration(seconds: Long): String {
    val minutes = seconds / 60
    val secs = seconds % 60
    return if (minutes > 0) String.format("%d:%02d", minutes, secs) else "${secs}s"
}
