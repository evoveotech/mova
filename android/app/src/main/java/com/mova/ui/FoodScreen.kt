package com.mova.ui

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.material3.HorizontalDivider
import com.mova.R
import com.mova.analytics.FastingTimer
import com.mova.analytics.FoodLog
import com.mova.analytics.LogicalDay
import com.mova.data.FoodStore
import com.mova.data.WhoopDatabase
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// MARK: - Food page (spec 032 / F5-A) — the Android twin of FoodView.swift
//
// A logical-day log of what the wearer ate: day switcher on the 04:00-rollover day key, the day's
// summed totals up top, entries grouped into meals, and one sheet that adds or edits an entry.

/** The food log page. `seq` bumps on each write so the day reloads. */
@Composable
fun FoodScreen(viewModel: AppViewModel) {
    val context = LocalContext.current
    val store = remember(context) { FoodStore(WhoopDatabase.get(context.applicationContext)) }
    var seq by remember { mutableStateOf(0) }
    var dayKey by remember { mutableStateOf(LogicalDay.key(Instant.now())) }
    var foodDay by remember { mutableStateOf<FoodLog.FoodDay?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var logging by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<FoodLog.Entry?>(null) }
    val todayKey = LogicalDay.key(Instant.now())

    LaunchedEffect(dayKey, seq) {
        foodDay = runCatching { store.foodDay(dayKey) }.getOrNull()
        loaded = true
    }

    ScreenScaffold(
        title = stringResource(R.string.nav_food),
        subtitle = stringResource(R.string.food_subtitle),
        trailing = {
            IconButton(onClick = { logging = true }) {
                Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.food_log_action),
                     tint = Palette.accent)
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.screenRowSpacing)) {
            FastingCard(store = store, reloadKey = seq, onChanged = { seq++ })
            FoodDaySwitcher(dayKey = dayKey, todayKey = todayKey,
                            onSelect = { dayKey = it })
            if (loaded) {
                FoodTotalsCard(foodDay?.totals ?: FoodLog.FoodTotals())
                val day = foodDay
                if (day != null && day.meals.isNotEmpty()) {
                    day.meals.forEach { meal ->
                        FoodMealCard(meal = meal, onEntry = { editing = it })
                    }
                } else {
                    Text(stringResource(if (dayKey == todayKey) R.string.food_empty_today
                                        else R.string.food_empty_day),
                         style = MovaType.subhead, color = Palette.textSecondary)
                }
            }
        }
    }

    if (logging) {
        // A new entry seeds at now on today's page, else noon of the logical day on screen —
        // noon never straddles the 04:00 rollover.
        val seedAt = if (dayKey == todayKey) Instant.now()
            else LogicalDay.moment(onDay = dayKey, timeOf = Instant.now()) ?: Instant.now()
        FoodEntrySheet(store = store, entry = null, seedAt = seedAt,
                       onDismiss = { logging = false },
                       onChanged = { logging = false; seq++ })
    }
    editing?.let { entry ->
        FoodEntrySheet(store = store, entry = entry,
                       seedAt = Instant.ofEpochSecond(entry.loggedAt),
                       onDismiss = { editing = null },
                       onChanged = { editing = null; seq++ })
    }
}

/** The logical-day picker: prev/next chevrons step the calendar day the key names; a "Today" jump
 *  appears whenever the page is not on today. Swift twin: `FoodView.daySwitcher`. */
@Composable
private fun FoodDaySwitcher(dayKey: String, todayKey: String, onSelect: (String) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space12),
    ) {
        IconButton(onClick = { shiftDayKey(dayKey, -1)?.let(onSelect) }) {
            Icon(Icons.Filled.ChevronLeft,
                 contentDescription = stringResource(R.string.food_prev_day),
                 tint = Palette.accent)
        }
        Spacer(Modifier.weight(1f))
        Text(foodDayLabel(dayKey, todayKey), style = MovaType.headline,
             color = Palette.textPrimary)
        Spacer(Modifier.weight(1f))
        IconButton(onClick = { shiftDayKey(dayKey, 1)?.let(onSelect) },
                   enabled = dayKey < todayKey) {
            Icon(Icons.Filled.ChevronRight,
                 contentDescription = stringResource(R.string.food_next_day),
                 tint = if (dayKey < todayKey) Palette.accent else Palette.textTertiary)
        }
        if (dayKey != todayKey) {
            TextButton(onClick = { onSelect(todayKey) }) {
                Text(stringResource(R.string.food_today), style = MovaType.subhead,
                     color = Palette.accent)
            }
        }
    }
}

/** The day key in words — "Today"/"Yesterday" where the logical day reads so, else a date. */
@Composable
private fun foodDayLabel(dayKey: String, todayKey: String): String {
    if (dayKey == todayKey) return stringResource(R.string.food_today)
    if (dayKey == shiftDayKey(todayKey, -1)) return stringResource(R.string.food_yesterday)
    return runCatching {
        LocalDate.parse(dayKey).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
    }.getOrDefault(dayKey)
}

/** `dayKey` moved `delta` calendar days (LocalDate steps, so DST cannot skip or repeat). */
private fun shiftDayKey(dayKey: String, delta: Long): String? =
    runCatching { LocalDate.parse(dayKey).plusDays(delta).toString() }.getOrNull()

// MARK: - Fasting card (spec 033 / F5-B)

/** One clock beside the meals: idle it offers a length and Start; running it shows how long the
 *  fast has lasted, the time left when a length was chosen, and End. The fasts that ended today
 *  and yesterday stand under it. No streaks, no badges, no phases: it says how long, nothing
 *  about what a fast does. Swift twin: `FoodView.fastingCard` + `FoodView.fastTargetName`.
 *
 *  `reloadKey` bumps whenever the page's entries reload — a meal logged while a fast runs can
 *  raise the meal question, so the card re-reads on the same key.
 */
@Composable
private fun FastingCard(store: FoodStore, reloadKey: Int, onChanged: () -> Unit) {
    val scope = rememberCoroutineScope()
    var running by remember { mutableStateOf<FastingTimer.Fast?>(null) }
    var ended by remember { mutableStateOf<List<FastingTimer.Line>>(emptyList()) }
    var lastTarget by remember { mutableStateOf<Long?>(null) }
    var pending by remember { mutableStateOf(false) }
    /// The length picked for the next fast; `picked` distinguishes "not picked yet" from the
    /// wearer's explicit "No set length" (same `Int??` shape the Swift `nextTarget` carries).
    var nextTarget by remember { mutableStateOf<Long?>(null) }
    var nextPicked by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<FastingTimer.Line?>(null) }
    var now by remember { mutableStateOf(Instant.now().epochSecond) }

    fun reload() {
        scope.launch {
            running = store.runningFast()
            ended = store.endedFasts(days = 2).mapNotNull { FastingTimer.line(it) }
            lastTarget = store.lastFastTargetMinutes()
            pending = store.pendingFastQuestion() != null
        }
    }

    LaunchedEffect(reloadKey) { reload() }
    // The elapsed figure ticks while a fast runs — the Swift side's `Text(timerInterval:)`.
    LaunchedEffect(running != null) {
        if (running != null) {
            while (true) { delay(1_000); now = Instant.now().epochSecond }
        }
    }

    MovaCard {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            val fast = running
            if (fast != null) {
                FastRunningRow(fast, now = now,
                               onEnd = { scope.launch { store.stopFast(); reload(); onChanged() } },
                               onTarget = { m ->
                                   scope.launch { store.setFastTarget(m); reload() }
                               })
            } else {
                FastIdleRow(
                    selected = if (nextPicked) nextTarget else lastTarget,
                    onPick = { nextTarget = it; nextPicked = true },
                    onStart = {
                        scope.launch {
                            store.startFast(if (nextPicked) nextTarget else lastTarget)
                            reload()
                        }
                    })
            }
            if (pending) {
                FastQuestionRow(
                    onAnswer = { endFast ->
                        scope.launch { store.answerFast(endFast); reload(); onChanged() }
                    })
            }
            ended.forEach { line ->
                HorizontalDivider(color = Palette.hairline)
                FastEndedRow(line, onDelete = { deleting = line })
            }
        }
    }

    deleting?.let { line ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.fasting_delete_confirm)) },
            confirmButton = {
                TextButton(onClick = {
                    deleting = null
                    scope.launch { store.deleteFast(line.id); reload() }
                }) { Text(stringResource(R.string.fasting_delete_action)) }
            },
            dismissButton = {
                TextButton(onClick = { deleting = null }) {
                    Text(stringResource(R.string.food_cancel))
                }
            },
        )
    }
}

/** Idle: the timer's name, the length menu (preselected to the last used length), Start.
 *  Swift twin: `FoodView.idleFastView`. */
@Composable
private fun FastIdleRow(selected: Long?, onPick: (Long?) -> Unit, onStart: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        FastIcon()
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.fasting_timer), style = MovaType.body,
                 color = Palette.textPrimary)
            FastLengthMenu(selected = selected, onPick = onPick)
        }
        FastActionButton(label = stringResource(R.string.fasting_start),
                         icon = Icons.Filled.PlayArrow, onClick = onStart)
    }
}

/** Running: "Fasting since HH:MM", the live elapsed figure, the length menu (it changes the
 *  running fast's target), the time left or "Length reached", and End.
 *  Swift twin: `FoodView.runningFastView`. */
@Composable
private fun FastRunningRow(fast: FastingTimer.Fast, now: Long, onEnd: () -> Unit,
                           onTarget: (Long?) -> Unit) {
    val status = FastingTimer.status(fast, now)
    Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        Row(verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            FastIcon()
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.fasting_since,
                                    Instant.ofEpochSecond(fast.startTs)
                                        .atZone(ZoneId.systemDefault()).toLocalTime()
                                        .format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))),
                     style = MovaType.footnote, color = Palette.textSecondary)
                Text(status.elapsedText, style = MovaType.title2, color = Palette.textPrimary)
            }
            FastActionButton(label = stringResource(R.string.fasting_end),
                             icon = Icons.Filled.Stop, onClick = onEnd)
        }
        Row(verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            FastLengthMenu(selected = fast.targetMinutes, onPick = onTarget)
            Spacer(Modifier.weight(1f))
            if (status.targetEndTs != null) {
                if (status.targetReached) {
                    Text(stringResource(R.string.fasting_reached), style = MovaType.footnote,
                         color = Palette.textSecondary)
                } else if (status.remainingText != null) {
                    Text(stringResource(R.string.fasting_left) + " " + status.remainingText,
                         style = MovaType.footnote, color = Palette.textSecondary)
                }
            }
        }
    }
}

/** The one question a meal during a fast asks: "did this end your fast?" — answered once.
 *  Swift twin: `FoodView.pendingQuestionRow`. */
@Composable
private fun FastQuestionRow(onAnswer: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        Text(stringResource(R.string.fasting_question), style = MovaType.footnote,
             color = Palette.textSecondary, modifier = Modifier.weight(1f))
        TextButton(onClick = { onAnswer(true) }) {
            Text(stringResource(R.string.fasting_end), style = MovaType.footnote)
        }
        TextButton(onClick = { onAnswer(false) }) {
            Text(stringResource(R.string.fasting_keep), style = MovaType.footnote)
        }
    }
}

/** One ended fast: "Fasted 16 h 10" plus the times it spanned; delete through the dialog.
 *  Swift twin: `FoodView.endedFastRow`. */
@Composable
private fun FastEndedRow(line: FastingTimer.Line, onDelete: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.fasting_fasted, line.durationText),
                 style = MovaType.body, color = Palette.textPrimary)
            val fmt = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
            val from = Instant.ofEpochSecond(line.startTs).atZone(ZoneId.systemDefault())
                .toLocalTime().format(fmt)
            val to = Instant.ofEpochSecond(line.endTs).atZone(ZoneId.systemDefault())
                .toLocalTime().format(fmt)
            Text(stringResource(R.string.fasting_span, from, to),
                 style = MovaType.footnote, color = Palette.textSecondary)
        }
        IconButton(onClick = onDelete) {
            Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.fasting_delete),
                 tint = Palette.textSecondary)
        }
    }
}

/** The timer icon — the same glyph circle the Swift card draws. */
@Composable
private fun FastIcon() {
    Icon(Icons.Filled.Timer, contentDescription = null, tint = Palette.accent,
         modifier = Modifier
             .size(34.dp)
             .clip(RoundedCornerShape(17.dp))
             .background(Palette.accent.copy(alpha = 0.2f))
             .padding(7.dp))
}

/** The compact accent action the card's Start/End use — the Swift `.borderedProminent` chip. */
@Composable
private fun FastActionButton(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector,
                             onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .background(Palette.accent)
            .clickable(onClick = onClick)
            .padding(horizontal = Metrics.space12, vertical = Metrics.space8),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space4),
    ) {
        Icon(icon, contentDescription = null, tint = Palette.surfaceBase,
             modifier = Modifier.size(14.dp))
        Text(label, style = MovaType.footnote, color = Palette.surfaceBase)
    }
}

/** The length picker: no set length, or one of the timer's plain choices.
 *  Swift twin: `FoodView.fastLengthMenu`. */
@Composable
private fun FastLengthMenu(selected: Long?, onPick: (Long?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .clickable { open = true }
            .padding(vertical = Metrics.space4),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(selected?.let { stringResource(R.string.fasting_length, fastTargetName(it)) }
                 ?: fastTargetName(null),
             style = MovaType.footnote, color = Palette.accent)
        Icon(Icons.Filled.ChevronRight, contentDescription = null, tint = Palette.accent,
             modifier = Modifier.size(12.dp))
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(fastTargetName(null)) },
                onClick = { onPick(null); open = false })
            FastingTimer.TARGET_HOURS.forEach { hours ->
                DropdownMenuItem(
                    text = { Text(fastTargetName(hours * 60L)) },
                    onClick = { onPick(hours * 60L); open = false })
            }
        }
    }
}

/** A length as the picker names it: "16 h", or "No set length".
 *  Swift twin: `FoodView.fastTargetName`. */
@Composable
private fun fastTargetName(minutes: Long?): String =
    if (minutes != null && minutes > 0) stringResource(R.string.fasting_hours, minutes / 60)
    else stringResource(R.string.fasting_length_none)

/** The day's summed intake: kcal always, each macro only when some entry knew it. */
@Composable
private fun FoodTotalsCard(totals: FoodLog.FoodTotals) {
    MovaCard {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space6)) {
            Text(stringResource(R.string.food_day_total), style = MovaType.caption,
                 color = Palette.textSecondary)
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
                Row(verticalAlignment = Alignment.Bottom,
                    horizontalArrangement = Arrangement.spacedBy(Metrics.space4)) {
                    Text(totals.kcal.roundToInt().toString(), style = MovaType.number(32f),
                         color = Palette.textPrimary)
                    Text(stringResource(R.string.food_kcal_unit), style = MovaType.subhead,
                         color = Palette.textSecondary)
                }
                Spacer(Modifier.weight(1f))
                totals.proteinG?.let {
                    Text(stringResource(R.string.food_macro_protein, it.roundToInt()),
                         style = MovaType.footnote, color = Palette.textSecondary)
                }
                totals.carbsG?.let {
                    Text(stringResource(R.string.food_macro_carbs, it.roundToInt()),
                         style = MovaType.footnote, color = Palette.textSecondary)
                }
                totals.fatG?.let {
                    Text(stringResource(R.string.food_macro_fat, it.roundToInt()),
                         style = MovaType.footnote, color = Palette.textSecondary)
                }
            }
        }
    }
}

/** One meal group: its kind and subtotal up top, the entries under it in eating order. */
@Composable
private fun FoodMealCard(meal: FoodLog.Meal, onEntry: (FoodLog.Entry) -> Unit) {
    MovaCard {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(mealLabel(meal.kind), style = MovaType.headline, color = Palette.textPrimary)
                Spacer(Modifier.weight(1f))
                Text(stringResource(R.string.food_kcal_value, meal.totals.kcal.roundToInt()),
                     style = MovaType.footnote, color = Palette.textTertiary)
            }
            meal.entries.forEach { entry -> FoodEntryRow(entry) { onEntry(entry) } }
        }
    }
}

/** One log line: time, name (+note), kcal; taps open the editor. */
@Composable
private fun FoodEntryRow(entry: FoodLog.Entry, onEdit: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .clickable(onClick = onEdit)
            .padding(vertical = Metrics.space8, horizontal = Metrics.space4),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
    ) {
        Text(
            Instant.ofEpochSecond(entry.loggedAt).atZone(ZoneId.systemDefault())
                .toLocalTime().format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)),
            style = MovaType.caption, color = Palette.textTertiary,
        )
        Column(Modifier.weight(1f)) {
            Text(entry.name, style = MovaType.body, color = Palette.textPrimary)
            entry.note?.takeIf { it.isNotEmpty() }?.let {
                Text(it, style = MovaType.footnote, color = Palette.textSecondary, maxLines = 2)
            }
        }
        Text(stringResource(R.string.food_kcal_value, entry.kcal.roundToInt()),
             style = MovaType.body, color = Palette.textSecondary)
    }
}

/** A picked meal in words — Kotlin twin of `MealKindText.name`. */
@Composable
private fun mealLabel(kind: FoodLog.MealKind): String = stringResource(when (kind) {
    FoodLog.MealKind.BREAKFAST -> R.string.food_meal_breakfast
    FoodLog.MealKind.LUNCH -> R.string.food_meal_lunch
    FoodLog.MealKind.DINNER -> R.string.food_meal_dinner
    FoodLog.MealKind.SNACK -> R.string.food_meal_snack
})

/** The add/edit sheet: name + kcal are the entry; macros, meal pick and note are optional. An
 *  empty macro field means "unknown", not zero. Swift twin: `FoodEntrySheet`. */
@Composable
private fun FoodEntrySheet(
    store: FoodStore,
    entry: FoodLog.Entry?,
    seedAt: Instant,
    onDismiss: () -> Unit,
    onChanged: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isExisting = entry != null
    var name by remember { mutableStateOf(entry?.name.orEmpty()) }
    var kcalText by remember { mutableStateOf(entry?.let { "%.0f".format(it.kcal) } ?: "") }
    var proteinText by remember { mutableStateOf(entry?.proteinG?.let { "%.1f".format(it) } ?: "") }
    var carbsText by remember { mutableStateOf(entry?.carbsG?.let { "%.1f".format(it) } ?: "") }
    var fatText by remember { mutableStateOf(entry?.fatG?.let { "%.1f".format(it) } ?: "") }
    var at by remember { mutableStateOf(entry?.let { Instant.ofEpochSecond(it.loggedAt) } ?: seedAt) }
    var meal by remember { mutableStateOf(entry?.meal?.let { FoodLog.MealKind.of(it) }) }
    var note by remember { mutableStateOf(entry?.note.orEmpty()) }
    var saving by remember { mutableStateOf(false) }
    var confirmingDelete by remember { mutableStateOf(false) }

    /** A typed number or null; an empty optional field is "unknown", not zero. A comma decimal
     *  separator parses too — half the shipped locales type it. */
    fun parse(text: String): Double? {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return null
        return trimmed.replace(',', '.').toDoubleOrNull()
    }

    val parsedKcal = parse(kcalText)
    val canSave = name.isNotBlank() && parsedKcal != null && parsedKcal >= 0 && parsedKcal < 50_000 &&
        listOf(proteinText, carbsText, fatText).all { field ->
            field.isBlank() || parse(field)?.let { it >= 0 && it < 1_000_000 } == true
        }

    MovaBottomSheet(onDismiss = onDismiss) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Text(stringResource(if (isExisting) R.string.food_edit_title else R.string.food_log_title),
                 style = MovaType.headline, color = Palette.textPrimary)
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                label = { Text(stringResource(R.string.food_name_hint), style = MovaType.footnote) },
                singleLine = true,
                colors = editorFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space8)) {
                OutlinedTextField(
                    value = kcalText,
                    onValueChange = { kcalText = it },
                    label = { Text(stringResource(R.string.food_calories), style = MovaType.footnote) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                    colors = editorFieldColors(),
                    modifier = Modifier.weight(1f),
                )
                Text(stringResource(R.string.food_kcal_unit), style = MovaType.body,
                     color = Palette.textSecondary)
            }
            // When — date + time pickers (the pair Swift's DatePicker shows as one control).
            val atDate = at.atZone(ZoneId.systemDefault()).toLocalDate()
            val atTime = at.atZone(ZoneId.systemDefault()).toLocalTime()
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(Metrics.cornerSm))
                    .background(Palette.surfaceInset)
                    .clickable {
                        DatePickerDialog(
                            context,
                            { _, y, m, d ->
                                val picked = LocalDate.of(y, m + 1, d)
                                at = picked.atTime(atTime).atZone(ZoneId.systemDefault()).toInstant()
                            },
                            atDate.year, atDate.monthValue - 1, atDate.dayOfMonth,
                        ).show()
                    }
                    .padding(Metrics.space12),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(stringResource(R.string.food_when), style = MovaType.body,
                     color = Palette.textSecondary)
                Spacer(Modifier.weight(1f))
                Text(atDate.toString(), style = MovaType.body, color = Palette.textPrimary)
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(Metrics.cornerSm))
                    .background(Palette.surfaceInset)
                    .clickable {
                        TimePickerDialog(
                            context,
                            { _, h, min ->
                                at = atDate.atTime(LocalTime.of(h, min))
                                    .atZone(ZoneId.systemDefault()).toInstant()
                            },
                            atTime.hour, atTime.minute, false,
                        ).show()
                    }
                    .padding(Metrics.space12),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(stringResource(R.string.food_time), style = MovaType.body,
                     color = Palette.textSecondary)
                Spacer(Modifier.weight(1f))
                Text(atTime.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)),
                     style = MovaType.body, color = Palette.textPrimary)
            }
            MealPicker(selected = meal, onSelect = { meal = it })
            Text(stringResource(R.string.food_macros_section), style = MovaType.caption,
                 color = Palette.textSecondary)
            FoodMacroField(stringResource(R.string.food_protein), proteinText) { proteinText = it }
            FoodMacroField(stringResource(R.string.food_carbs), carbsText) { carbsText = it }
            FoodMacroField(stringResource(R.string.food_fat), fatText) { fatText = it }
            OutlinedTextField(
                value = note,
                onValueChange = { note = it },
                label = { Text(stringResource(R.string.food_note_hint), style = MovaType.footnote) },
                singleLine = false,
                colors = editorFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )
            PrimaryActionButton(
                label = stringResource(R.string.food_save),
                icon = Icons.Filled.Add,
                enabled = canSave && !saving,
                onClick = {
                    val kcal = parsedKcal ?: return@PrimaryActionButton
                    saving = true
                    scope.launch {
                        if (isExisting) {
                            store.updateFood(
                                entry!!.id, name = name.trim(), kcal = kcal,
                                proteinG = com.mova.analytics.FieldEdit.Write(parse(proteinText)),
                                carbsG = com.mova.analytics.FieldEdit.Write(parse(carbsText)),
                                fatG = com.mova.analytics.FieldEdit.Write(parse(fatText)),
                                at = at,
                                meal = com.mova.analytics.FieldEdit.Write(meal),
                                note = com.mova.analytics.FieldEdit.Write(note.ifEmpty { null }),
                            )
                        } else {
                            store.logFood(name.trim(), kcal, at, meal,
                                          parse(proteinText), parse(carbsText), parse(fatText),
                                          note.ifEmpty { null })
                        }
                        onChanged()
                    }
                },
            )
            if (isExisting) {
                PrimaryActionButton(
                    label = stringResource(R.string.food_delete),
                    icon = Icons.Filled.Delete,
                    enabled = !saving,
                    onClick = { confirmingDelete = true },
                )
            }
        }
    }

    if (confirmingDelete) {
        AlertDialog(
            onDismissRequest = { confirmingDelete = false },
            title = { Text(stringResource(R.string.food_delete_confirm)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingDelete = false
                    saving = true
                    scope.launch {
                        store.deleteFood(entry!!.id)
                        onChanged()
                    }
                }) { Text(stringResource(R.string.food_delete)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmingDelete = false }) {
                    Text(stringResource(R.string.food_cancel))
                }
            },
        )
    }
}

/** The meal picker: "From time" (unpicked — the time of day buckets it) or one of the four. */
@Composable
private fun MealPicker(selected: FoodLog.MealKind?, onSelect: (FoodLog.MealKind?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .background(Palette.surfaceInset)
            .clickable { open = true }
            .padding(Metrics.space12),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(R.string.food_meal_label), style = MovaType.body,
             color = Palette.textSecondary)
        Spacer(Modifier.weight(1f))
        Text(selected?.let { mealLabel(it) } ?: stringResource(R.string.food_meal_from_time),
             style = MovaType.body, color = Palette.textPrimary)
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.food_meal_from_time)) },
                onClick = { onSelect(null); open = false })
            FoodLog.MealKind.entries.forEach { kind ->
                DropdownMenuItem(
                    text = { Text(mealLabel(kind)) },
                    onClick = { onSelect(kind); open = false })
            }
        }
    }
}

/** Sheet field colours — same palette the weight editor uses (its copy is file-private there). */
@Composable
private fun editorFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = Palette.textPrimary,
    unfocusedTextColor = Palette.textPrimary,
    cursorColor = Palette.accent,
    focusedBorderColor = Palette.accent,
    unfocusedBorderColor = Palette.hairline,
    focusedLabelColor = Palette.accent,
    unfocusedLabelColor = Palette.textSecondary,
    focusedContainerColor = Palette.surfaceInset,
    unfocusedContainerColor = Palette.surfaceInset,
)

/** One optional gram field — blank stays unknown. */
@Composable
private fun FoodMacroField(label: String, value: String, onChange: (String) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space8)) {
        OutlinedTextField(
            value = value,
            onValueChange = onChange,
            label = { Text(label, style = MovaType.footnote) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            colors = editorFieldColors(),
            modifier = Modifier.weight(1f),
        )
        Text("g", style = MovaType.body, color = Palette.textSecondary)
    }
}
