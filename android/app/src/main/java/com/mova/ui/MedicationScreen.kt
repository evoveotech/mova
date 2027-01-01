package com.mova.ui

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Medication
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.mova.R
import com.mova.analytics.MedicationSchedule
import com.mova.data.Medication
import com.mova.data.MedicationDao
import com.mova.data.MedicationDose
import com.mova.data.MedicationStore
import com.mova.data.WhoopDatabase
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray

// MARK: - Medications (spec 044) — Compose twin of MedicationsView.swift
//
// The on-device medication plan + dose log. "Nobody glancing at my lock screen learns what I
// take" — the plan lives here; the reminder that fires is a generic "Time for your dose"
// notification that names nothing (FR-03), and tapping it lands back on this page.
//
// Data path: plan rows are ordinary mutable records under `mova-medication`; each scheduled
// instant materializes a `pending` dose the wearer confirms taken/skipped (FR-05). Deleting a
// plan keeps its dose rows — the honest record outlives the plan (FR-07). NOT medical
// software: it records what you tell it and reminds you when you asked; it never advises.

@Composable
fun MedicationScreen(vm: AppViewModel) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val store = remember(context) { MedicationStore(WhoopDatabase.get(context.applicationContext)) }

    var meds by remember { mutableStateOf<List<Medication>>(emptyList()) }
    var windowDoses by remember { mutableStateOf<List<MedicationDose>>(emptyList()) }
    var loaded by remember { mutableStateOf(false) }
    var reloadSeq by remember { mutableIntStateOf(0) }

    var adding by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<Medication?>(null) }
    var confirmingDelete by remember { mutableStateOf<Medication?>(null) }

    suspend fun reload() {
        // Materialize the pinned window (enabled plans, [now−3d, now+3d]) then read it — one
        // pass feeds "today" AND the recent-adherence line.
        store.materializeWindow()
        meds = store.medications()
        val now = System.currentTimeMillis() / 1000
        windowDoses = store.dosesInRange(now - 3 * 86_400, now + 3 * 86_400)
        loaded = true
    }
    LaunchedEffect(reloadSeq) { withContext(Dispatchers.IO) { reload() } }

    /** A plan write must also re-arm the armed alarm set — the changed schedule replaces it
     *  wholesale (the persisted armed set makes orphans impossible, FR-07). */
    fun planChanged() {
        scope.launch(Dispatchers.IO) {
            runCatching { com.mova.notif.MedicationReminders.reschedule(context.applicationContext) }
            reload()
        }
    }

    val (todayFrom, todayTo) = remember {
        val start = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toEpochSecond()
        val end = LocalDate.now().plusDays(1).atStartOfDay(ZoneId.systemDefault()).toEpochSecond()
        start to end
    }

    LazyScreenScaffold(
        title = uiString(R.string.nav_medications),
        subtitle = uiString(R.string.l10n_medication_screen_your_plan_and_dose_log_the_reminder_name_b2d0c4ce),
    ) {
        // Header card: count + scope + add action.
        item {
            MovaCard(padding = 18.dp, tint = Palette.metricCyan) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(
                            modifier = Modifier
                                .size(30.dp)
                                .clip(RoundedCornerShape(9.dp))
                                .background(Palette.metricCyan.copy(alpha = 0.14f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Filled.Medication, contentDescription = null,
                                 tint = Palette.metricCyan, modifier = Modifier.size(16.dp))
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(medCountLine(meds), style = MovaType.headline, color = Palette.textPrimary)
                            Text(
                                uiString(R.string.l10n_medication_screen_stays_on_this_phone_unless_you_sign_in_t_d9d7ada9),
                                style = MovaType.footnote, color = Palette.textTertiary,
                            )
                        }
                    }
                    Text(
                        uiString(R.string.l10n_medication_screen_a_simple_plan_name_a_medicine_set_its_ti_638b7fcf),
                        style = MovaType.subhead, color = Palette.textSecondary,
                    )
                    PrimaryActionButton(
                        uiString(R.string.l10n_medication_screen_add_medication_bc685e9f),
                        Icons.Filled.Add,
                    ) { adding = true }
                }
            }
        }

        // The plan list — a user-entered, bounded set (kept in one item like LabBook's marker
        // list, not unbounded history).
        item {
            if (!loaded) {
                Text(
                    "…",
                    style = MovaType.subhead, color = Palette.textTertiary,
                    modifier = Modifier.padding(Metrics.space12),
                )
            } else if (meds.isEmpty()) {
                MovaCard {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(Icons.Filled.Medication, contentDescription = null,
                                 tint = Palette.textSecondary, modifier = Modifier.size(16.dp))
                            Text(uiString(R.string.l10n_medication_screen_no_medications_yet_5b88fc3a),
                                 style = MovaType.headline, color = Palette.textPrimary)
                        }
                        Text(
                            uiString(R.string.l10n_medication_screen_add_a_medicine_with_its_times_and_mova_r_d68f96a4),
                            style = MovaType.subhead, color = Palette.textSecondary,
                        )
                    }
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (med in meds) {
                        MedicationCard(
                            med = med,
                            todayDoses = windowDoses.filter {
                                it.medicationId == med.id && it.scheduledFor in todayFrom until todayTo
                            },
                            recentDoses = windowDoses.filter {
                                it.medicationId == med.id && it.scheduledFor < todayFrom
                            },
                            onToggle = { on ->
                                scope.launch(Dispatchers.IO) {
                                    store.setEnabled(med.id, on)
                                    planChanged()
                                }
                            },
                            onEdit = { editing = med },
                            onDelete = { confirmingDelete = med },
                            onMark = { dose, taken ->
                                scope.launch(Dispatchers.IO) {
                                    if (taken) store.markTaken(dose.id) else store.markSkipped(dose.id)
                                    reload()
                                }
                            },
                        )
                    }
                }
            }
        }

        // The reminder-preview card (FR-03 made visible): the exact generic payload, plus the
        // why — quiet hours never silence a dose reminder (NFR-03).
        item {
            MovaCard(tint = Palette.textTertiary) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(uiString(R.string.l10n_medication_screen_what_the_reminder_says_82741a37),
                         style = MovaType.headline, color = Palette.textPrimary)
                    Text(uiString(R.string.l10n_medication_screen_medication_reminder_time_for_your_dose_bfb573db),
                         style = MovaType.subhead, color = Palette.textSecondary)
                    Text(
                        uiString(R.string.l10n_medication_screen_deliberately_generic_the_notification_ne_782fc452),
                        style = MovaType.footnote, color = Palette.textTertiary,
                    )
                }
            }
        }

        item {
            Text(
                uiString(R.string.l10n_medication_screen_your_plan_and_dose_log_stay_on_this_phon_999982cc),
                style = MovaType.footnote, color = Palette.textTertiary,
            )
        }
    }

    if (adding) {
        MedicationEditorSheet(existing = null, onDismiss = { adding = false }) { row ->
            adding = false
            scope.launch(Dispatchers.IO) {
                store.upsert(row)
                planChanged()
            }
        }
    }
    editing?.let { med ->
        MedicationEditorSheet(existing = med, onDismiss = { editing = null }) { row ->
            editing = null
            scope.launch(Dispatchers.IO) {
                store.upsert(row)
                planChanged()
            }
        }
    }
    confirmingDelete?.let { med ->
        AlertDialog(
            onDismissRequest = { confirmingDelete = null },
            title = { Text(uiString(R.string.l10n_medication_screen_delete_this_medication_87688d26)) },
            text = { Text(uiString(R.string.l10n_medication_screen_reminders_stop_and_the_plan_is_removed_t_7f294891)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingDelete = null
                    scope.launch(Dispatchers.IO) {
                        store.delete(med.id)
                        planChanged()
                    }
                }) { Text(uiString(R.string.l10n_medication_screen_delete_plan_9c83b661), color = Palette.statusCritical) }
            },
            dismissButton = {
                TextButton(onClick = { confirmingDelete = null }) {
                    Text(uiString(R.string.l10n_medication_screen_keep_it_d9f36924))
                }
            },
        )
    }
}

/** Whole-phrase variants per count so translators see complete phrases (never stitched plurals)
 *  — twin of MedicationsView.countLine. */
@Composable
private fun medCountLine(meds: List<Medication>): String {
    val on = meds.count { it.enabled }
    return when (meds.size) {
        0 -> uiString(R.string.l10n_medication_screen_no_medications_yet_5b88fc3a)
        1 -> if (on == 1) uiString(R.string.l10n_medication_screen_1_medication_reminders_on_1508afcd)
             else uiString(R.string.l10n_medication_screen_1_medication_paused_b3c2c6ee)
        else -> when {
            on == meds.size -> uiString(
                R.string.l10n_medication_screen_d_medications_all_reminding_022374bb, meds.size)
            on == 0 -> uiString(R.string.l10n_medication_screen_d_medications_all_paused_0dd54d31, meds.size)
            else -> uiString(R.string.l10n_medication_screen_d_medications_d_reminding_afd2dd32,
                             meds.size, on)
        }
    }
}

@Composable
private fun MedicationCard(
    med: Medication,
    todayDoses: List<MedicationDose>,
    recentDoses: List<MedicationDose>,
    onToggle: (Boolean) -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
    onMark: (MedicationDose, Boolean) -> Unit,
) {
    MovaCard(tint = if (med.enabled) Palette.metricCyan else Palette.textTertiary) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(med.name, style = MovaType.headline, color = Palette.textPrimary)
                    med.doseText?.takeIf { it.isNotEmpty() }?.let {
                        Text(it, style = MovaType.subhead, color = Palette.textSecondary)
                    }
                }
                Text(
                    uiString(if (med.enabled) R.string.l10n_medication_screen_reminding_6d0e38d7
                             else R.string.l10n_medication_screen_paused_c7dfb6f1),
                    style = MovaType.caption, color = Palette.textTertiary,
                )
                Switch(
                    checked = med.enabled,
                    onCheckedChange = onToggle,
                    colors = SwitchDefaults.colors(checkedTrackColor = Palette.metricCyan),
                    modifier = Modifier.padding(start = 8.dp),
                )
            }

            Text(scheduleLine(med), style = MovaType.subhead, color = Palette.textSecondary)

            // Today — each scheduled slot as a status row; pending slots offer Take / Skip (FR-05).
            Text(uiString(R.string.l10n_medication_screen_today_24345a14),
                 style = MovaType.caption, color = Palette.textTertiary)
            if (todayDoses.isEmpty()) {
                Text(uiString(R.string.l10n_medication_screen_no_doses_scheduled_today_e47e34de),
                     style = MovaType.footnote, color = Palette.textTertiary)
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (dose in todayDoses) {
                        DoseRow(dose = dose, onMark = onMark)
                    }
                }
            }

            // Recent adherence — marks only; pending rows are un-acted, not failures.
            val taken = recentDoses.count { it.status == "taken" }
            val skipped = recentDoses.count { it.status == "skipped" }
            if (taken + skipped > 0) {
                Text(
                    uiString(R.string.l10n_medication_screen_recent_d_taken_d_skipped_856cf05a, taken, skipped),
                    style = MovaType.footnote, color = Palette.textTertiary,
                )
            }

            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = onEdit) {
                    Text(uiString(R.string.l10n_medication_screen_edit_5301648d), color = Palette.accent)
                }
                Spacer(Modifier.weight(1f))
                Icon(
                    Icons.Filled.Delete, contentDescription =
                        uiString(R.string.l10n_medication_screen_delete_this_medication_dose_history_is_k_e23eed3c),
                    tint = Palette.statusCritical,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .clickable(onClick = onDelete)
                        .padding(10.dp),
                )
            }
        }
    }
}

@Composable
private fun DoseRow(dose: MedicationDose, onMark: (MedicationDose, Boolean) -> Unit) {
    val time = Instant.ofEpochSecond(dose.scheduledFor).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(time, style = MovaType.subhead, color = Palette.textPrimary,
             modifier = Modifier.width(72.dp))
        when (dose.status) {
            "taken" -> Row(horizontalArrangement = Arrangement.spacedBy(4.dp),
                           verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Check, contentDescription = null,
                     tint = Palette.statusPositive, modifier = Modifier.size(14.dp))
                Text(uiString(R.string.l10n_medication_screen_taken_c66c12b9),
                     style = MovaType.footnote, color = Palette.statusPositive)
            }
            "skipped" -> Row(horizontalArrangement = Arrangement.spacedBy(4.dp),
                             verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Remove, contentDescription = null,
                     tint = Palette.textTertiary, modifier = Modifier.size(14.dp))
                Text(uiString(R.string.l10n_medication_screen_skipped_5a000ad7),
                     style = MovaType.footnote, color = Palette.textTertiary)
            }
            else -> {
                Text(uiString(R.string.l10n_medication_screen_due_145caf29),
                     style = MovaType.footnote, color = Palette.statusWarning)
                Spacer(Modifier.weight(1f))
                TextButton(onClick = { onMark(dose, true) }) {
                    Text(uiString(R.string.l10n_medication_screen_take_56806a1f), color = Palette.accent)
                }
                TextButton(onClick = { onMark(dose, false) }) {
                    Text(uiString(R.string.l10n_medication_screen_skip_3da47453),
                         color = Palette.textSecondary)
                }
            }
        }
    }
}

/** "08:00 · 20:00 — every day" / "08:00 — Mon · Wed · Fri" (+ "· until yyyy-MM-dd" when bounded)
 *  — twin of MedicationsView.scheduleLine. */
@Composable
private fun scheduleLine(med: Medication): String {
    val times = MedicationSchedule.parseTimes(med.timesJson)
        .joinToString(" · ") { "%02d:%02d".format(it.hour, it.minute) }
    val days = MedicationSchedule.parseWeekdays(med.weekdaysJson)
    val daysText = if (days.isEmpty()) uiString(R.string.l10n_medication_screen_every_day_a3fd743a)
        else days.sorted().joinToString(" · ") { isoWeekdayName(it) }
    var line = if (times.isEmpty()) daysText else "$times — $daysText"
    med.endDay?.let { line += " · " + uiString(R.string.l10n_medication_screen_until_s_c246d4ea, it) }
    return line
}

/** ISO weekday (1=Mon…7=Sun) → short name — the medication-schedule numbering; the alarm
 *  screens' `smartAlarmWeekdayName` is Calendar-numbered (1=Sun). */
private fun isoWeekdayName(iso: Int): String = when (iso) {
    1 -> "Mon"; 2 -> "Tue"; 3 -> "Wed"; 4 -> "Thu"; 5 -> "Fri"; 6 -> "Sat"; 7 -> "Sun"; else -> "?"
}

// MARK: - Editor sheet

/** Add/edit a plan — the MovaBottomSheet form idiom (twin of the MedicationEditorView sheet).
 *  Times are a set of "HH:MM" wall-clock slots (at least one); weekday chips pick ISO days —
 *  none selected means EVERY day (the schedule encoding's own semantics, FR-02). */
@Composable
private fun MedicationEditorSheet(
    existing: Medication?,
    onDismiss: () -> Unit,
    onSave: (Medication) -> Unit,
) {
    val context = LocalContext.current
    var name by remember { mutableStateOf(existing?.name ?: "") }
    var doseText by remember { mutableStateOf(existing?.doseText ?: "") }
    var times by remember {
        mutableStateOf(MedicationSchedule.parseTimes(existing?.timesJson ?: "[]")
            .map { LocalTime.of(it.hour, it.minute) }.sorted()
            .ifEmpty { listOf(LocalTime.of(8, 0)) })
    }
    var weekdays by remember {
        mutableStateOf(MedicationSchedule.parseWeekdays(existing?.weekdaysJson ?: "[]"))
    }
    var start by remember {
        mutableStateOf(existing?.startDay?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
            ?: LocalDate.now())
    }
    var hasEnd by remember { mutableStateOf(existing?.endDay != null) }
    var end by remember {
        mutableStateOf(existing?.endDay?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
            ?: LocalDate.now())
    }

    val canSave = name.isNotBlank() && times.isNotEmpty()
    val isoOrder = listOf(1, 2, 3, 4, 5, 6, 7)

    MovaBottomSheet(onDismiss = onDismiss) {
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space12)) {
            Text(
                uiString(if (existing == null) R.string.l10n_medication_screen_add_medication_bc685e9f
                         else R.string.l10n_medication_screen_edit_medication_ad548ac8),
                style = MovaType.headline, color = Palette.textPrimary,
            )
            OutlinedTextField(
                value = name, onValueChange = { name = it },
                label = { Text(uiString(R.string.l10n_medication_screen_name_709a2322), style = MovaType.footnote) },
                placeholder = { Text(uiString(R.string.l10n_medication_screen_e_g_metformin_b42ad82a)) },
                singleLine = true,
                colors = editorFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = doseText, onValueChange = { doseText = it },
                label = { Text(uiString(R.string.l10n_medication_screen_dose_optional_a30c7ea8), style = MovaType.footnote) },
                placeholder = { Text(uiString(R.string.l10n_medication_screen_e_g_500_mg_shown_in_app_only_never_in_th_a7553981)) },
                singleLine = true,
                colors = editorFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )

            // Times — each slot opens the platform time picker; FR-02 stores them as "HH:MM".
            Text(uiString(R.string.l10n_medication_screen_times_4b0f911f),
                 style = MovaType.caption, color = Palette.textTertiary)
            times.forEachIndexed { i, t ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(Metrics.cornerSm))
                        .background(Palette.surfaceInset)
                        .clickable {
                            TimePickerDialog(
                                context,
                                { _, h, min -> times = times.toMutableList().also { it[i] = LocalTime.of(h, min) } },
                                t.hour, t.minute, false,
                            ).show()
                        }
                        .padding(Metrics.space12),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(t.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)),
                         style = MovaType.body, color = Palette.textPrimary)
                    Spacer(Modifier.weight(1f))
                    if (times.size > 1) {
                        Icon(
                            Icons.Filled.Remove, contentDescription =
                                uiString(R.string.l10n_medication_screen_remove_this_time_8ffb24ee),
                            tint = Palette.textTertiary,
                            modifier = Modifier
                                .size(28.dp)
                                .clip(CircleShape)
                                .clickable { times = times.toMutableList().also { it.removeAt(i) } }
                                .padding(4.dp),
                        )
                    }
                }
            }
            TextButton(onClick = { times = (times + LocalTime.of(8, 0)).sorted() }) {
                Text(uiString(R.string.l10n_medication_screen_add_a_time_18a4dd16), color = Palette.accent)
            }

            // Days — none selected = every day (the encoding's own semantics).
            Text(uiString(R.string.l10n_medication_screen_days_f6bb0f46),
                 style = MovaType.caption, color = Palette.textTertiary)
            Text(uiString(R.string.l10n_medication_screen_pick_days_or_leave_all_off_for_every_day_24b04a8b),
                 style = MovaType.footnote, color = Palette.textTertiary)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (day in isoOrder) {
                    val on = day in weekdays
                    Text(
                        isoWeekdayName(day),
                        style = MovaType.caption,
                        color = if (on) Palette.metricCyan else Palette.textSecondary,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (on) Palette.metricCyan.copy(alpha = 0.25f)
                                        else Palette.surfaceRaised)
                            .clickable {
                                weekdays = if (on) weekdays - day else weekdays + day
                            }
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                    )
                }
            }

            // Plan dates — startDay required; endDay optional (unset = runs until paused/deleted).
            Text(uiString(R.string.l10n_medication_screen_plan_dates_582d532a),
                 style = MovaType.caption, color = Palette.textTertiary)
            DateRow(label = uiString(R.string.l10n_medication_screen_starts_fc612a2f), day = start) { picked ->
                start = picked
                if (hasEnd && end.isBefore(picked)) end = picked
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(uiString(R.string.l10n_medication_screen_has_an_end_date_e41a0a91),
                     style = MovaType.body, color = Palette.textPrimary,
                     modifier = Modifier.weight(1f))
                Switch(checked = hasEnd, onCheckedChange = { hasEnd = it })
            }
            if (hasEnd) {
                DateRow(label = uiString(R.string.l10n_medication_screen_ends_91856dcb), day = end) { end = it }
            }

            PrimaryActionButton(
                label = uiString(if (existing == null) R.string.l10n_medication_screen_add_to_plan_8ce82b2f
                                 else R.string.l10n_medication_screen_save_changes_179359b3),
                icon = Icons.Filled.Add,
                enabled = canSave,
                onClick = {
                    val now = System.currentTimeMillis() / 1000
                    // FR-02: plain JSON arrays are the ONLY portable encoding — the Swift
                    // decoder reads the same bytes.
                    val row = Medication(
                        id = existing?.id ?: UUID.randomUUID().toString(),
                        deviceId = MedicationDao.MEDICATION_DEVICE_ID,
                        name = name.trim(),
                        doseText = doseText.trim().ifEmpty { null },
                        timesJson = JSONArray(times.map { "%02d:%02d".format(it.hour, it.minute) }).toString(),
                        weekdaysJson = JSONArray(weekdays.sorted().toList()).toString(),
                        startDay = start.toString(),
                        endDay = if (hasEnd) end.toString() else null,
                        enabled = existing?.enabled ?: true,
                        createdAt = existing?.createdAt ?: now,
                        updatedAt = now,
                    )
                    onSave(row)
                },
            )
        }
    }
}

// The file-local editor field palette — same copy as FoodScreen/MarkerEditorScreen (the idiom
// is per-file `private`, keeping each screen's colours self-contained).
@Composable
private fun editorFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = Palette.textPrimary,
    unfocusedTextColor = Palette.textPrimary,
    cursorColor = Palette.accent,
    focusedBorderColor = Palette.accent,
    unfocusedBorderColor = Palette.hairline,
    focusedContainerColor = Palette.surfaceInset,
    unfocusedContainerColor = Palette.surfaceInset,
)

/** One labelled date row opening the platform date picker (the FoodScreen "when" idiom). */
@Composable
private fun DateRow(label: String, day: LocalDate, onPick: (LocalDate) -> Unit) {
    val context = LocalContext.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(Metrics.cornerSm))
            .background(Palette.surfaceInset)
            .clickable {
                DatePickerDialog(
                    context,
                    { _, y, m, d -> onPick(LocalDate.of(y, m + 1, d)) },
                    day.year, day.monthValue - 1, day.dayOfMonth,
                ).show()
            }
            .padding(Metrics.space12),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = MovaType.body, color = Palette.textSecondary)
        Spacer(Modifier.weight(1f))
        Text(day.toString(), style = MovaType.body, color = Palette.textPrimary)
    }
}
