package com.mova.ingest

import java.nio.ByteBuffer
import java.security.MessageDigest
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.util.Locale

/** The verified German kilogram workout-history export, with one workout per block. */
internal object AlphaWorkoutCsv {
    const val MAX_BYTES = 4L * 1024 * 1024
    private val dateShape = Regex("""\d{4}-\d{2}-\d{2}.*""")
    private val time = DateTimeFormatter.ofPattern("uuuu-MM-dd H:mm 'Uhr'", Locale.ROOT)
        .withResolverStyle(ResolverStyle.STRICT)
    private val duration = Regex("""(\d{1,6})(?::([0-5]\d))? (Std\.|Min\.|s)""")
    private val heading = Regex("""[0-9]+\.\s+(.+)""")
    private val load = Regex("""[+]?[0-9]+(?:,[0-9]+)?""")
    private val integer = Regex("""[0-9]+""")
    private val weighted = listOf("#", "KG", "WDH")
    private val unweighted = listOf("#", "WDH")

    enum class Problem { WORKOUT, TIME_ZONE, EXERCISE, COLUMNS, SET, RECORD, EMPTY_WORKOUT }

    data class Warning(val record: Int, val problem: Problem)
    data class Set(val index: Int, val reps: Int, val originalKg: String?, val weightKg: Double?)
    data class Exercise(val heading: String, val note: String?, val sets: List<Set>)
    data class Workout(
        val key: String,
        val sourceOrdinal: Int,
        val title: String,
        val localStart: String,
        val startTs: Long,
        val durationSeconds: Long,
        val zoneId: String,
        val offsetSeconds: Int,
        val exercises: List<Exercise>,
        val record: Int,
    ) {
        val setCount get() = exercises.sumOf { it.sets.size }
    }

    data class Result(val workouts: List<Workout>, val warnings: List<Warning>, val skippedSets: Int)

    fun parse(bytes: ByteArray, zone: ZoneId): Result {
        require(bytes.size <= MAX_BYTES)
        val text = Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString().removePrefix("\uFEFF")
        requireValidQuoting(text)
        val records = CsvTable.parseRecords(text, ';')
        val starts = records.indices.filter { index ->
            val row = records[index]
            val first = row.first().trim()
            val isChild = first == "#" || integer.matches(first) || heading.matches(first)
            val hasDate = row.getOrNull(1)?.trim()?.matches(dateShape) == true
            val hasDuration = row.getOrNull(2)?.trim()?.matches(duration) == true
            (row.size == 3 && (hasDate || hasDuration || !isChild)) || (hasDate && !isChild)
        }
        val warnings = mutableListOf<Warning>()
        val workouts = mutableListOf<Workout>()
        val occurrences = mutableMapOf<String, Int>()
        var skippedSets = 0

        val firstStart = starts.firstOrNull() ?: records.size
        for (index in 0 until firstStart) {
            if (records[index].any { it.isNotBlank() }) warnings += Warning(index + 1, Problem.RECORD)
        }
        for ((ordinal, index) in starts.withIndex()) {
            val end = starts.getOrNull(ordinal + 1) ?: records.size
            val header = records[index]
            val localStart = header[1].trim()
            val local = runCatching { LocalDateTime.parse(localStart, time) }.getOrNull()
            val seconds = header.getOrNull(2)?.trim()?.let(::durationSeconds)
            if (header.size != 3 || header[0].isBlank() || local == null || seconds == null) {
                warnings += Warning(index + 1, Problem.WORKOUT)
                continue
            }
            val offset = zone.rules.getValidOffsets(local).singleOrNull()
            if (offset == null) {
                warnings += Warning(index + 1, Problem.TIME_ZONE)
                continue
            }

            val exercises = mutableListOf<Exercise>()
            var sets: MutableList<Set>? = null
            var setHeader: List<String>? = null
            for (record in index + 1 until end) {
                val fields = records[record]
                if (fields.all { it.isBlank() }) continue
                val first = fields.first().trim()
                val name = heading.matchEntire(first)?.groupValues?.get(1)
                val problem = when {
                    name != null -> {
                        setHeader = null
                        sets = mutableListOf()
                        exercises += Exercise(name, fields.getOrNull(1)?.takeUnless(String::isBlank), sets)
                        if (fields.size > 2) Problem.EXERCISE else null
                    }
                    first == "#" -> {
                        setHeader = fields.map(String::trim).takeIf { it == weighted || it == unweighted }
                        if (sets == null || setHeader == null) Problem.COLUMNS else null
                    }
                    integer.matches(first) -> {
                        val columns = setHeader
                        if (sets == null || columns == null || fields.size != columns.size) {
                            Problem.SET
                        } else if (fields.drop(1).all { it.trim() == "-" }) {
                            skippedSets++
                            null
                        } else {
                            val set = parseSet(fields.map(String::trim), columns == weighted)
                            if (set == null) Problem.SET else {
                                sets += set
                                null
                            }
                        }
                    }
                    else -> {
                        sets = null
                        setHeader = null
                        Problem.RECORD
                    }
                }
                if (problem != null) warnings += Warning(record + 1, problem)
            }
            if (exercises.none { it.sets.isNotEmpty() }) {
                warnings += Warning(index + 1, Problem.EMPTY_WORKOUT)
                continue
            }
            val fingerprint = fingerprint(records.subList(index, end))
            val occurrence = occurrences.getOrDefault(fingerprint, 0)
            occurrences[fingerprint] = occurrence + 1
            workouts += Workout(
                "alpha-v1-$fingerprint-$occurrence", ordinal, header[0], localStart,
                local.toEpochSecond(offset), seconds, zone.id, offset.totalSeconds, exercises, index + 1,
            )
        }
        return Result(workouts, warnings, skippedSets)
    }

    // The shared tokenizer tolerates incomplete quotes for other import formats. A
    // malformed quote here can swallow a workout boundary, so reject that file.
    private fun requireValidQuoting(text: String) {
        var index = 0
        var fieldStart = true
        var quoted = false
        var justClosed = false
        while (index < text.length) {
            val char = text[index]
            when {
                quoted && char == '"' -> {
                    if (text.getOrNull(index + 1) == '"') index++
                    else {
                        quoted = false
                        justClosed = true
                    }
                }
                quoted -> Unit
                char == ';' || char == '\r' || char == '\n' -> {
                    fieldStart = true
                    justClosed = false
                }
                char == '"' && fieldStart -> {
                    quoted = true
                    fieldStart = false
                }
                else -> {
                    require(!justClosed && char != '"')
                    fieldStart = false
                }
            }
            index++
        }
        require(!quoted)
    }

    private fun durationSeconds(value: String): Long? {
        val match = duration.matchEntire(value) ?: return null
        val (amount, minutes, unit) = match.destructured
        val count = amount.toLong()
        if (minutes.isNotEmpty() && unit != "Std.") return null
        return when (unit) {
            "Std." -> count * 3600 + (minutes.toLongOrNull() ?: 0) * 60
            "Min." -> count * 60
            else -> count
        }
    }

    private fun parseSet(fields: List<String>, hasLoad: Boolean): Set? {
        val index = fields[0].toIntOrNull()?.takeIf { it > 0 } ?: return null
        val reps = fields.last().takeIf(integer::matches)?.toIntOrNull() ?: return null
        val original = if (hasLoad) fields[1].takeIf(load::matches) ?: return null else null
        val kilograms = original?.replace(',', '.')?.toDoubleOrNull()?.takeIf { it.isFinite() }
        if (original != null && kilograms == null) return null
        return Set(index, reps, original, kilograms?.takeUnless { original.startsWith('+') })
    }

    /** Structural framing keeps delimiters in descriptions from changing a block's identity. */
    private fun fingerprint(records: List<List<String>>): String {
        val digest = MessageDigest.getInstance("SHA-256")
        fun token(value: String) {
            val bytes = value.replace("\r\n", "\n").replace('\r', '\n').toByteArray(Charsets.UTF_8)
            digest.update(bytes.size.toString().toByteArray(Charsets.US_ASCII))
            digest.update(':'.code.toByte())
            digest.update(bytes)
        }
        for (record in records) {
            if (record.all { it.isBlank() }) continue
            token(record.size.toString())
            record.forEach(::token)
        }
        return digest.digest().joinToString("") { "%02x".format(Locale.ROOT, it.toInt() and 0xff) }
    }
}
