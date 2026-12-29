package com.mova.ui

import android.app.DatePickerDialog
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.WaterDrop
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import com.mova.analytics.GoalMeasure
import com.mova.analytics.WeightSeries
import com.mova.analytics.WeightTrendSummary
import com.mova.data.BodyWeightStore
import com.mova.R
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.launch

// MARK: - Weigh-in logbook sheet (spec 031) — the Android twin of WeightLogSheet.swift
//
// Two bottom sheets over `bodyWeightEntry`: the logbook (union entries, trend readout, newest
// first) and the editor (number + when + note + water mark). Own rows edit and delete; imported
// days are read-only — `WeightEntry.isEditable` is the gate, same as Apple.

/** The weigh-in logbook: hero + trend + sparkline + entries + a Log button. Internal `seq` bumps
 *  on each write so the list reloads; the owning screen re-reads on dismiss. */
@Composable
internal fun WeightDetailSheet(
    store: BodyWeightStore,
    unitSystem: UnitSystem,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var seq by remember { mutableStateOf(0) }
    val summary by produceState<WeightTrendSummary?>(null, seq) {
        value = runCatching { store.weightTrendSummary() }.getOrNull()
    }
    val entries by produceState<List<WeightSeries.WeightEntry>>(emptyList(), seq) {
        value = runCatching { store.weightEntries() }.getOrDefault(emptyList())
    }
    val points by produceState<List<WeightSeries.WeightPoint>>(emptyList(), seq) {
        value = runCatching { store.weightSeriesLast(days = 180) }.getOrDefault(emptyList())
    }
    var editing by remember { mutableStateOf<WeightSeries.WeightEntry?>(null) }
    var logging by remember { mutableStateOf(false) }

    MovaBottomSheet(onDismiss = onDismiss) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Text(stringResource(R.string.weight_logbook_title), style = MovaType.headline,
                 color = Palette.textPrimary)
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
                summary?.let { s ->
                    Text(UnitFormatter.massFromKilograms(s.latestKg, unitSystem),
                         style = MovaType.title1, color = Palette.textPrimary)
                }
                MiniSpark(points.takeLast(45).map { it.value }, Palette.accent,
                          modifier = Modifier.weight(1f).height(40.dp))
            }
            summary?.let { s ->
                if (s.isTrendReliable) {
                    val trend = buildString {
                        append(stringResource(R.string.weight_trend_label))
                        append(" ")
                        append(UnitFormatter.massFromKilograms(s.trendKg, unitSystem))
                        s.ratePerWeekKg?.let { rate ->
                            val shown = if (unitSystem == UnitSystem.IMPERIAL)
                                UnitFormatter.kgToPounds(rate) else rate
                            append(" · ")
                            append("%+.1f %s/wk".format(shown, UnitFormatter.massUnit(unitSystem)))
                        }
                    }
                    Text(trend, style = MovaType.caption, color = Palette.textSecondary)
                }
            }
            PrimaryActionButton(
                label = stringResource(R.string.weight_log_action),
                icon = Icons.Filled.Add,
                onClick = { logging = true },
            )
            entries.take(12).forEach { entry ->
                WeightEntryRow(entry = entry, unitSystem = unitSystem,
                               onEdit = if (entry.isEditable) ({ editing = entry }) else null)
            }
            if (entries.isEmpty()) {
                Text(stringResource(R.string.weight_no_entries), style = MovaType.caption,
                     color = Palette.textTertiary)
            }
        }
    }

    if (logging) {
        WeightEditorSheet(
            store = store, entry = null,
            seedKg = points.lastOrNull()?.value ?: summary?.latestKg ?: 75.0,
            unitSystem = unitSystem,
            onDismiss = { logging = false },
            onChanged = { logging = false; seq++ },
        )
    }
    editing?.let { entry ->
        WeightEditorSheet(
            store = store, entry = entry,
            seedKg = entry.value, unitSystem = unitSystem,
            onDismiss = { editing = null },
            onChanged = { editing = null; seq++ },
        )
    }
}

/** One logbook row: day, weight, source for imported days, water mark, note. Tappable only when
 *  MOVA owns the row. */
@Composable
private fun WeightEntryRow(
    entry: WeightSeries.WeightEntry,
    unitSystem: UnitSystem,
    onEdit: (() -> Unit)?,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .then(if (onEdit != null) Modifier.clickable(onClick = onEdit) else Modifier)
            .padding(vertical = Metrics.space8, horizontal = Metrics.space4),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
    ) {
        Text(entry.day, style = MovaType.caption, color = Palette.textSecondary)
        Text(UnitFormatter.massFromKilograms(entry.value, unitSystem),
             style = MovaType.body, color = Palette.textPrimary)
        if (entry.source != WeightSeries.WeightSource.MANUAL) {
            Text(stringResource(if (entry.source == WeightSeries.WeightSource.APPLE_HEALTH)
                                R.string.weight_source_apple else R.string.weight_source_imported),
                 style = MovaType.footnote, color = Palette.textTertiary)
        }
        entry.waterMark?.let {
            Icon(Icons.Filled.WaterDrop, contentDescription = null, tint = Palette.metricCyan,
                 modifier = Modifier.height(14.dp))
        }
        entry.note?.takeIf { it.isNotEmpty() }?.let {
            Text(it, style = MovaType.footnote, color = Palette.textTertiary, maxLines = 1)
        }
        Spacer(Modifier.weight(1f))
        if (onEdit != null) {
            Icon(Icons.Filled.ChevronRight, contentDescription = null, tint = Palette.textTertiary)
        }
    }
}

/** The weigh-in editor: a number, when, an optional note, an optional water mark. Save writes
 *  kilograms — the field converts display units at the edge. Delete exists only on an existing
 *  entry. Kotlin twin of `WeightLogSheet`. */
@Composable
private fun WeightEditorSheet(
    store: BodyWeightStore,
    entry: WeightSeries.WeightEntry?,
    seedKg: Double,
    unitSystem: UnitSystem,
    onDismiss: () -> Unit,
    onChanged: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isExisting = entry != null
    val shownSeed = if (unitSystem == UnitSystem.IMPERIAL) UnitFormatter.kgToPounds(seedKg) else seedKg
    var text by remember { mutableStateOf("%.1f".format(shownSeed)) }
    var at by remember {
        mutableStateOf(entry?.takenAt ?: Instant.now())
    }
    var note by remember { mutableStateOf(entry?.note.orEmpty()) }
    var waterMark by remember { mutableStateOf(entry?.waterMark) }
    var saving by remember { mutableStateOf(false) }

    /** The typed value back in kilograms — comma decimals accepted (half the shipped locales
     *  offer "," on the number pad); the same plausibility bounds the trend fold applies. */
    val parsedKg: Double? = remember(text, unitSystem) {
        val entered = text.replace(',', '.').trim().toDoubleOrNull()?.takeIf { it > 0 }
        entered?.let {
            val kg = if (unitSystem == UnitSystem.IMPERIAL)
                it / UnitFormatter.POUNDS_PER_KILOGRAM else it
            kg.takeIf { k -> GoalMeasure.isPlausible(k, GoalMeasure.WEIGHT_TREND) }
        }
    }

    MovaBottomSheet(onDismiss = onDismiss) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Text(stringResource(if (isExisting) R.string.weight_edit_title else R.string.weight_log_title),
                 style = MovaType.headline, color = Palette.textPrimary)
            Row(verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space8)) {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                    colors = editorFieldColors(),
                    modifier = Modifier.weight(1f),
                )
                Text(UnitFormatter.massUnit(unitSystem), style = MovaType.body,
                     color = Palette.textSecondary)
            }
            if (text.isNotEmpty() && parsedKg == null) {
                Text(stringResource(R.string.weight_out_of_range,
                                    UnitFormatter.massFromKilograms(GoalMeasure.WEIGHT_TREND.minVal, unitSystem),
                                    UnitFormatter.massFromKilograms(GoalMeasure.WEIGHT_TREND.maxVal, unitSystem)),
                     style = MovaType.footnote, color = Palette.statusWarning)
            }
            // When — a day picker; the time of day keeps the logged instant's clock time on edit,
            // now for a new weigh-in.
            val atDate = at.atZone(ZoneId.systemDefault()).toLocalDate()
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(Metrics.cornerSm))
                    .background(Palette.surfaceInset)
                    .clickable {
                        DatePickerDialog(
                            context,
                            { _, y, m, d ->
                                val day = LocalDate.of(y, m + 1, d)
                                at = day.atTime(at.atZone(ZoneId.systemDefault()).toLocalTime())
                                    .atZone(ZoneId.systemDefault()).toInstant()
                            },
                            atDate.year, atDate.monthValue - 1, atDate.dayOfMonth,
                        ).apply { datePicker.maxDate = System.currentTimeMillis() }.show()
                    }
                    .padding(Metrics.space12),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Metrics.space8),
            ) {
                Text(stringResource(R.string.weight_when_label), style = MovaType.body,
                     color = Palette.textSecondary)
                Spacer(Modifier.weight(1f))
                Text(atDate.toString(), style = MovaType.body, color = Palette.textPrimary)
            }
            OutlinedTextField(
                value = note,
                onValueChange = { note = it },
                label = { Text(stringResource(R.string.weight_note_hint), style = MovaType.footnote) },
                singleLine = false,
                colors = editorFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )
            WeightMarkPicker(selected = waterMark, onSelect = { waterMark = it })
            Text(stringResource(R.string.weight_mark_footer), style = MovaType.footnote,
                 color = Palette.textTertiary)
            PrimaryActionButton(
                label = stringResource(R.string.weight_save),
                icon = Icons.Filled.Add,
                enabled = parsedKg != null && !saving,
                onClick = {
                    val kg = parsedKg ?: return@PrimaryActionButton
                    saving = true
                    scope.launch {
                        if (isExisting) {
                            store.updateWeight(entry!!.id, kg, at, note.ifEmpty { null }, waterMark)
                        } else {
                            store.logWeight(kg, at, note.ifEmpty { null },
                                            WeightSeries.WeightSource.MANUAL, waterMark)
                        }
                        onChanged()
                    }
                },
            )
            if (isExisting) {
                PrimaryActionButton(
                    label = stringResource(R.string.weight_delete),
                    icon = Icons.Filled.Delete,
                    enabled = !saving,
                    onClick = {
                        saving = true
                        scope.launch {
                            store.deleteWeight(entry!!.id)
                            onChanged()
                        }
                    },
                )
            }
        }
    }
}

/** The water-mark picker: none, or what moved the water — the same five marks Apple offers. */
@Composable
private fun WeightMarkPicker(selected: String?, onSelect: (String?) -> Unit) {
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
        Text(stringResource(R.string.weight_mark_label), style = MovaType.body,
             color = Palette.textSecondary)
        Spacer(Modifier.weight(1f))
        Text(selected?.let { waterMarkLabel(it) } ?: stringResource(R.string.weight_mark_none),
             style = MovaType.body, color = Palette.textPrimary)
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.weight_mark_none)) },
                onClick = { onSelect(null); open = false })
            listOf("creatineStarted", "creatineStopped", "period", "saltyOrParty", "newMedicine")
                .forEach { mark ->
                    DropdownMenuItem(
                        text = { Text(waterMarkLabel(mark)) },
                        onClick = { onSelect(mark); open = false })
                }
        }
    }
}

/** A stored water-mark token in words — Kotlin twin of `WaterMarkText.name`. */
@Composable
private fun waterMarkLabel(mark: String): String = stringResource(when (mark) {
    "creatineStarted" -> R.string.weight_mark_creatine_started
    "creatineStopped" -> R.string.weight_mark_creatine_stopped
    "period" -> R.string.weight_mark_period
    "saltyOrParty" -> R.string.weight_mark_salty
    "newMedicine" -> R.string.weight_mark_medicine
    else -> R.string.weight_mark_none
})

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
