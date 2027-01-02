package com.mova.analytics

/**
 * Spec 043: the "one line logs anything" parser — Kotlin twin of `QuickLogParser.swift`.
 *
 * A single plain-English line becomes a typed intent the Log sheet routes through the
 * existing stores — a weigh-in, a food entry, a caffeine intake, or a journal note. Pure and
 * deterministic: single pass, no regex engine, so this twin and the Swift one cannot disagree
 * on regex semantics (NFR-01). Grammar order is fixed — weight, then caffeine, then food,
 * then note — first match wins. The corpus in `Tools/QuickLogOracle` pins every branch
 * byte-identically against Swift (`QuickLogParserTest`).
 */
sealed interface QuickLogIntent {
    /** A weigh-in. [kg] is ALWAYS kilograms — lb input converts at parse, like the lifting
     *  importers. Guaranteed > 0: a non-positive value parses [Invalid], not a nonsense weigh-in. */
    data class Weight(val kg: Double) : QuickLogIntent

    /** "about [kcal] kcal of [name]". [meal] comes from a leading meal word; [kcal] > 0. */
    data class Food(val name: String, val kcal: Double, val meal: FoodLog.MealKind?) : QuickLogIntent

    /** A caffeine intake; [mg] is null when the line named no amount ("coffee"). */
    data class Caffeine(val mg: Double?) : QuickLogIntent

    /** Everything else — lands as a journal note, never an error. Carries the ORIGINAL line
     *  (an `@HH:MM` suffix stays in the text: a note keeps its line, FR-02/FR-05). */
    data class Note(val text: String) : QuickLogIntent

    /** The line trimmed to nothing, or a weight/food line whose value can't be stored
     *  (`0 kg`, `0 kcal`). The sheet disables Log on this — nothing is written. */
    data object Invalid : QuickLogIntent
}

data class QuickLogParse(
    /** Minutes since local midnight when the line ended in `@HH:MM` (`@8:05`, `@16:30`).
     *  Food and caffeine honour it as the record's time; weight ignores it (a weigh-in is a
     *  day-level record) and a note keeps the token in its text. null when absent or malformed. */
    val atMinutes: Int?,
    val intent: QuickLogIntent,
)

object QuickLogParser {

    /** lb → kg, the same literal the lifting importers and nutrition CSV importer use. */
    const val LB_TO_KG: Double = 0.45359237

    private val weightKeywords = setOf("weight", "weigh", "weighed", "weigh-in", "weighin", "kg")
    private val kgUnits = setOf("kg", "kgs", "kilo", "kilos", "kilogram", "kilograms")
    private val lbUnits = setOf("lb", "lbs", "pound", "pounds")
    private val mgUnits = setOf("mg", "milligram", "milligrams")
    private val meals = mapOf(
        "breakfast" to FoodLog.MealKind.BREAKFAST, "lunch" to FoodLog.MealKind.LUNCH,
        "dinner" to FoodLog.MealKind.DINNER, "snack" to FoodLog.MealKind.SNACK,
    )

    /** Whole-word caffeine signals. Two-word phrases match consecutive tokens; `pre-workout`
     *  and friends arrive as one token. A line with a `kcal` amount is NEVER caffeine — the
     *  kcal makes it food (e.g. "tea and biscuits 300 kcal"). */
    private val caffeineSingles = setOf(
        "coffee", "espresso", "caffeine", "tea", "cola", "coke", "pepsi", "matcha",
        "latte", "cappuccino", "americano", "mocha", "macchiato", "decaf", "mate",
        "pre-workout", "preworkout", "redbull",
    )
    private val caffeinePairs = listOf(
        listOf("energy", "drink"), listOf("energy", "shot"), listOf("pre", "workout"),
        listOf("green", "tea"), listOf("black", "tea"), listOf("iced", "coffee"),
        listOf("iced", "tea"), listOf("cold", "brew"), listOf("diet", "coke"),
        listOf("coca", "cola"), listOf("red", "bull"), listOf("flat", "white"),
        listOf("chai", "latte"), listOf("herbal", "tea"), listOf("sweet", "tea"),
    )

    /** Parse one line into an intent. [line] is the raw field contents — trimming, case and
     *  punctuation normalisation happen inside so both platforms see identical inputs. */
    fun parse(line: String): QuickLogParse {
        // Trim set is ASCII-only on purpose: Kotlin's `trim` and Swift's Unicode whitespace
        // sets disagree on NBSP — a fixed set keeps the twins byte-identical on exotic input.
        val original = line.trim(' ', '\t', '\n', '\r')
        if (original.isEmpty()) return QuickLogParse(null, QuickLogIntent.Invalid)

        // Trailing `@HH:MM` (1-2 digit hour 0-23, 2-digit minute 0-59) is a time, stripped before
        // the grammar sees the line. A malformed `@x` stays part of the text.
        var atMinutes: Int? = null
        var working = original
        val tokens0 = cleanedTokens(original)
        tokens0.lastOrNull()?.let { last ->
            if (last.startsWith("@") && last.length >= 4) {
                parseClock(last.substring(1))?.let { mins ->
                    atMinutes = mins
                    working = original.substring(0, original.length - last.length)
                }
            }
        }

        val tokens = cleanedTokens(working)
        if (tokens.isEmpty()) {
            // "@8:00" alone — the time can't be the whole log line.
            return QuickLogParse(null, QuickLogIntent.Note(original))
        }

        weightIntent(tokens)?.let { return QuickLogParse(atMinutes, it) }
        caffeineIntent(tokens)?.let { return QuickLogParse(atMinutes, it) }
        foodIntent(tokens)?.let { return QuickLogParse(atMinutes, it) }
        return QuickLogParse(atMinutes, QuickLogIntent.Note(original))
    }

    // MARK: - Grammar lanes (evaluated in declaration order — first match wins)

    /** `weight|weigh|kg NN(.N)? <unit>?` or a bare `NN(.N)? kg|lb` (unit fused or separate).
     *  Value must be > 0 — `0 kg` is [QuickLogIntent.Invalid], matching `logWeight`'s own
     *  `kg <= 0` guard. */
    private fun weightIntent(tokens: List<String>): QuickLogIntent? {
        var body = tokens
        if (weightKeywords.contains(body.firstOrNull())) {
            body = body.drop(1)
            if (body.isEmpty()) return null
        } else if (body.size != 1 && body.size != 2) {
            return null   // a bare quantity line is at most `NN unit`
        }
        val q = quantity(body) ?: return null
        return when {
            q.unit != null && lbUnits.contains(q.unit) -> {
                val kg = q.value * LB_TO_KG
                if (kg > 0) QuickLogIntent.Weight(kg) else QuickLogIntent.Invalid
            }
            q.unit != null && kgUnits.contains(q.unit) ->
                if (q.value > 0) QuickLogIntent.Weight(q.value) else QuickLogIntent.Invalid
            q.unit == null -> {
                // Unit only optional when an explicit weight keyword led the line.
                if (!weightKeywords.contains(tokens.firstOrNull())) return null
                if (q.value > 0) QuickLogIntent.Weight(q.value) else QuickLogIntent.Invalid
            }
            else -> null
        }
    }

    /** A caffeine keyword with an optional `NN mg` amount (fused or separate). No `kcal` may
     *  appear — that makes the line food. Whole-word matches only ("team" is not "tea"). */
    private fun caffeineIntent(tokens: List<String>): QuickLogIntent? {
        if (!containsCaffeineKeyword(tokens) || tokens.contains("kcal")) return null
        for (i in tokens.indices) {
            val q = splitQuantity(tokens[i]) ?: continue
            if (q.unit != null) {
                if (mgUnits.contains(q.unit)) {
                    return QuickLogIntent.Caffeine(if (q.value > 0) q.value else null)
                }
            } else if (i + 1 < tokens.size && mgUnits.contains(tokens[i + 1])) {
                return QuickLogIntent.Caffeine(if (q.value > 0) q.value else null)
            }
        }
        return QuickLogIntent.Caffeine(null)
    }

    /** `… NN kcal` (fused or separate) or `<meal-word> … NN` with the bare trailing number read
     *  as kcal (`lunch pasta 650`). The name is the line minus the amount and a leading meal
     *  word; an empty name borrows the meal word, and a still-empty name is not food at all. */
    private fun foodIntent(tokens: List<String>): QuickLogIntent? {
        var meal: FoodLog.MealKind? = null
        var body = tokens
        meals[body.firstOrNull()]?.let { meal = it; body = body.drop(1) }

        var kcal: Double? = null
        var nameTokens = body
        // fused `650kcal`, or `650 kcal` as the last pair
        val last = body.lastOrNull()
        val lastQ = last?.let { splitQuantity(it) }
        if (lastQ != null && lastQ.unit == "kcal") {
            kcal = lastQ.value; nameTokens = nameTokens.dropLast(1)
        } else if (body.size >= 2 && last == "kcal") {
            val q = splitQuantity(body[body.size - 2])
            if (q != null && q.unit == null) {
                kcal = q.value; nameTokens = nameTokens.dropLast(2)
            }
        } else if (meal != null && lastQ != null && lastQ.unit == null) {
            kcal = lastQ.value; nameTokens = nameTokens.dropLast(1)
        }
        val k = kcal ?: return null
        if (k <= 0) return QuickLogIntent.Invalid

        var name = nameTokens.joinToString(" ")
        if (name.isEmpty() && meal != null) name = tokens.first()
        if (name.isEmpty()) return null
        return QuickLogIntent.Food(name, k, meal)
    }

    // MARK: - Scanners (no regex — plain token walks so the twins stay honest)

    /** Lowercased, whitespace-split tokens with edge punctuation stripped for matching.
     *  `john.` reads as `john` — punctuation never decides a keyword. */
    private fun cleanedTokens(s: String): List<String> =
        s.lowercase().split(' ', '\t', '\n', '\r')
            .map { it.trim('.', ',', '!', '?', ';', ':') }
            .filter { it.isNotEmpty() }

    /** `NN` or `NN.ff` optionally fused with a unit suffix: `75`, `75kg`, `80mg`, `650kcal`.
     *  Plain digits and dots only — commas and exponents are never numbers here. */
    private fun splitQuantity(token: String): Quantity? {
        var i = 0
        var seenDigit = false
        var seenDot = false
        while (i < token.length) {
            val c = token[i]
            if (c in '0'..'9') seenDigit = true
            else if (c == '.' && !seenDot) seenDot = true
            else break
            i++
        }
        if (!seenDigit) return null
        val value = token.substring(0, i).toDoubleOrNull() ?: return null
        return Quantity(value, if (i == token.length) null else token.substring(i))
    }

    private data class Quantity(val value: Double, val unit: String?)

    /** A token list that is exactly one quantity: `NN`, `NN unit`, or the fused `NNunit`. */
    private fun quantity(tokens: List<String>): Quantity? {
        if (tokens.size == 1) return splitQuantity(tokens[0])
        if (tokens.size == 2) {
            val q = splitQuantity(tokens[0])
            if (q != null && q.unit == null) return Quantity(q.value, tokens[1])
        }
        return null
    }

    /** `@h:mm` / `@hh:mm` — hour 0-23, minute 0-59, both digit runs. Returns minutes. */
    private fun parseClock(s: String): Int? {
        val colon = s.indexOf(':')
        if (colon < 0) return null
        val h = s.substring(0, colon)
        val m = s.substring(colon + 1)
        if (h.isEmpty() || h.length > 2 || m.length != 2) return null
        if (!h.all { it in '0'..'9' } || !m.all { it in '0'..'9' }) return null
        val hour = h.toIntOrNull() ?: return null
        val min = m.toIntOrNull() ?: return null
        if (hour > 23 || min > 59) return null
        return hour * 60 + min
    }

    private fun containsCaffeineKeyword(tokens: List<String>): Boolean {
        for (i in tokens.indices) {
            if (caffeineSingles.contains(tokens[i])) return true
            if (i + 1 < tokens.size && caffeinePairs.contains(listOf(tokens[i], tokens[i + 1]))) return true
        }
        return false
    }
}
