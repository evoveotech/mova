package com.mova.analytics

import java.util.Locale

/** Pure formatter for the per-sample (t, soc) battery log line, kept out of the
 *  Android-bound BLE client so it is JVM-unit-testable. Matches the Swift "bank soc=.. t=..s" shape
 *  (#713). No em-dashes. */
object BatterySocLine {
    fun format(pct: Double, tSeconds: Long): String =
        "bank soc=${String.format(Locale.US, "%.1f", pct)} t=${tSeconds}s"
}
