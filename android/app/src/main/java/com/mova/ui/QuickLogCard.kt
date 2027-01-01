package com.mova.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.mova.R
import com.mova.analytics.FoodLog
import com.mova.analytics.QuickLogIntent
import com.mova.analytics.QuickLogParser
import com.mova.data.BodyWeightStore
import com.mova.data.FoodStore
import com.mova.data.JournalEntry
import com.mova.data.WhoopDatabase
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/**
 * Spec 043: "one line logs anything." A single field parses through `QuickLogParser` (the
 * spec-043 twin — deterministic, oracle-pinned against Swift) and shows WHAT the line became
 * before anything is written (FR-03). Confirm routes the intent through the existing stores —
 * weigh-in → `body_weight_entry`, food → `food_entry`, caffeine → the existing
 * SharedPreferences lane, everything else → a journal note. No new table, no new dedup keys.
 * Sits first in the Insights "log today" block, above the journal card.
 * Twin of `Strand/Screens/QuickLogCard.swift`.
 */
@Composable
internal fun QuickLogCard(vm: AppViewModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var line by remember { mutableStateOf("") }
    var loggedLabel by remember { mutableStateOf<String?>(null) }
    var logging by remember { mutableStateOf(false) }

    val parsed = remember(line) { QuickLogParser.parse(line) }
    val intent = parsed.intent
    val canLog = intent !is QuickLogIntent.Invalid && !logging

    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        Row(modifier = Modifier.fillMaxWidth()) {
            Column(modifier = Modifier.weight(1f)) {
                Overline(uiString(R.string.l10n_quick_log_log_8bf95ea3))
                Text(uiString(R.string.l10n_quick_log_quick_log_e4ba08a9),
                     style = MovaType.title2, color = Palette.textPrimary)
            }
        }
        MovaCard {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(uiString(R.string.l10n_quick_log_one_line_logs_a_weigh_in_76065ae2),
                     style = MovaType.footnote, color = Palette.textTertiary)

                OutlinedTextField(
                    value = line,
                    onValueChange = { line = it; loggedLabel = null },
                    placeholder = {
                        Text(uiString(R.string.l10n_quick_log_e_g_lunch_pasta_650_16_49b295cf),
                             style = MovaType.body, color = Palette.textTertiary)
                    },
                    singleLine = true,
                    textStyle = MovaType.body,
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.fillMaxWidth(),
                )

                // "What the line became" — live, before any write (FR-03). Weight is a day-level
                // record, so no clock; food/caffeine show the `@HH:MM` time or "now"; a note
                // says so.
                when {
                    loggedLabel != null ->
                        Text(loggedLabel!!, style = MovaType.footnote, color = Palette.statusPositive)
                    line.isBlank() ->
                        Text(uiString(R.string.l10n_quick_log_type_one_line_nothing_is_written_74b798e8),
                             style = MovaType.footnote, color = Palette.textTertiary)
                    else ->
                        Text(interpretationText(parsed.atMinutes, intent),
                             style = MovaType.footnote,
                             color = if (canLog) Palette.textSecondary else Palette.statusWarning)
                }

                Row(verticalAlignment = Alignment.CenterVertically) {
                    PrimaryActionButton(
                        label = uiString(R.string.l10n_quick_log_log_8bf95ea3),
                        icon = Icons.Filled.Add,
                        enabled = canLog,
                        onClick = {
                            logging = true
                            scope.launch {
                                loggedLabel = write(context, vm, parsed.atMinutes, intent)
                                if (loggedLabel != null) line = ""
                                logging = false
                            }
                        },
                    )
                }
                TextButton(
                    onClick = { line = ""; loggedLabel = null },
                    enabled = line.isNotEmpty(),
                ) {
                    Text(uiString(R.string.l10n_quick_log_clear_719ea396),
                         style = MovaType.body, color = Palette.textSecondary)
                }
            }
        }
    }
}

// MARK: - Interpretation copy

@Composable
private fun interpretationText(atMinutes: Int?, intent: QuickLogIntent): String = when (intent) {
    is QuickLogIntent.Weight -> uiString(
        R.string.l10n_quick_log_weigh_in_1_s_today_ec488fae,
        String.format(Locale.ROOT, "%.1f kg", intent.kg),
    )
    is QuickLogIntent.Food -> {
        val mealClause = intent.meal?.let { " · " + mealLabel(it) } ?: ""
        uiString(R.string.l10n_quick_log_food_1_s_2_s_3_36b10c83,
                 intent.name, "${intent.kcal.toInt()} ${uiString(R.string.food_kcal_unit)}",
                 mealClause, timeClause(atMinutes))
    }
    is QuickLogIntent.Caffeine -> {
        val mgPart = intent.mg?.let { " · ${it.toInt()} mg" } ?: ""
        uiString(R.string.l10n_quick_log_caffeine_1_s_2_s_7ad9bf55, mgPart, timeClause(atMinutes))
    }
    is QuickLogIntent.Note -> uiString(R.string.l10n_quick_log_journal_note_8e90e570)
    QuickLogIntent.Invalid -> uiString(R.string.l10n_quick_log_can_t_store_that_check_the_b6bdc828)
}

@Composable
private fun mealLabel(meal: FoodLog.MealKind): String = when (meal) {
    FoodLog.MealKind.BREAKFAST -> uiString(R.string.food_meal_breakfast)
    FoodLog.MealKind.LUNCH -> uiString(R.string.food_meal_lunch)
    FoodLog.MealKind.DINNER -> uiString(R.string.food_meal_dinner)
    FoodLog.MealKind.SNACK -> uiString(R.string.food_meal_snack)
}

@Composable
private fun timeClause(atMinutes: Int?): String = when (atMinutes) {
    null -> uiString(R.string.l10n_quick_log_now_c9bc849a)
    else -> uiString(R.string.l10n_quick_log_today_1_s_b52d10e5, timeString(atMinutes))
}

private fun timeString(minutes: Int): String =
    LocalTime.of(minutes / 60, minutes % 60)
        .format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(Locale.getDefault()))

// MARK: - Write

/// The exact write paths every other logging surface uses — same stores, same dedup keys,
/// same sync. `@HH:MM` lands on today's clock; weight stays a day-level record; a note
/// keeps its line (the `@…` stays in the text per FR-05). Returns the confirmation line,
/// null when the store refused the write.
private suspend fun write(
    context: android.content.Context,
    vm: AppViewModel,
    atMinutes: Int?,
    intent: QuickLogIntent,
): String? {
    val at = atMinutes?.let {
        LocalDate.now().atTime(it / 60, it % 60).atZone(ZoneId.systemDefault()).toInstant()
    } ?: Instant.now()
    return when (intent) {
        is QuickLogIntent.Weight ->
            BodyWeightStore(WhoopDatabase.get(context.applicationContext))
                .logWeight(intent.kg, Instant.now())
                ?.let { context.getString(R.string.l10n_quick_log_logged_a_weigh_in_94626826) }
        is QuickLogIntent.Food ->
            if (FoodStore(WhoopDatabase.get(context.applicationContext))
                    .logFood(intent.name, intent.kcal, at, intent.meal))
                context.getString(R.string.l10n_quick_log_logged_food_41f86d5b)
            else null
        is QuickLogIntent.Caffeine -> {
            addCaffeineIntake(context, at.epochSecond, intent.mg?.toString())
            context.getString(R.string.l10n_quick_log_logged_caffeine_c6e026f0)
        }
        is QuickLogIntent.Note -> {
            vm.repo.upsertJournal(
                listOf(JournalEntry(JOURNAL_DEVICE_ID, journalDayKey(), "note",
                                    answeredYes = true, notes = intent.text)),
            )
            context.getString(R.string.l10n_quick_log_logged_a_note_3f0c75ca)
        }
        QuickLogIntent.Invalid -> null
    }
}
