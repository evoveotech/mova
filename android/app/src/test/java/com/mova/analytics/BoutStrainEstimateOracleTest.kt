package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Byte-identical parity oracle for `StrainScorer.boutStrainEstimate`, against the compiled Swift twin.
 *
 * The expected block is the verbatim stdout of the Swift `boutStrainEstimate` (and every pure function
 * it calls — `zoneWeight`, `trimpToStrain`, `logMapDenominator`) extracted from
 * `Packages/StrandAnalytics/.../StrainScorer.swift` and compiled standalone (`swiftc -O`) over the same
 * input spread. Imported workouts store this number, so the two platforms must agree bit-for-bit —
 * the estimate is a stored value, not a display nicety.
 */
class BoutStrainEstimateOracleTest {
    @Test
    fun `every bout matches the compiled Swift twin`() {
        val out = StringBuilder()
        for (avg in listOf(60.0, 80.0, 100.0, 120.0, 140.0, 160.0, 180.0, 195.0)) {
            for (dur in listOf(300.0, 1200.0, 3600.0, 7200.0)) {
                val s = StrainScorer.boutStrainEstimate(avgBpm = avg, durationS = dur, restingHR = 60.0)
                out.append(String.format(java.util.Locale.ROOT, "avg=%.0f dur=%.0f rhr=60 -> %s%n", avg, dur, show(s)))
            }
        }
        for (rhr in listOf(45.0, 50.0, 70.0)) {
            val s = StrainScorer.boutStrainEstimate(avgBpm = 140.0, durationS = 3600.0, restingHR = rhr)
            out.append(String.format(java.util.Locale.ROOT, "avg=140 dur=3600 rhr=%.0f -> %s%n", rhr, show(s)))
        }
        out.append("edge-dur0 -> " + show(StrainScorer.boutStrainEstimate(avgBpm = 140.0, durationS = 0.0, restingHR = 60.0)) + "\n")
        out.append("edge-avg0 -> " + show(StrainScorer.boutStrainEstimate(avgBpm = 0.0, durationS = 3600.0, restingHR = 60.0)) + "\n")
        out.append("edge-maxLErhr -> " + show(StrainScorer.boutStrainEstimate(avgBpm = 140.0, durationS = 3600.0, maxHR = 55.0, restingHR = 60.0)) + "\n")
        out.append("edge-female -> " + show(StrainScorer.boutStrainEstimate(avgBpm = 140.0, durationS = 3600.0, restingHR = 60.0, sex = "female")) + "\n")
        assertEquals(SWIFT.trimStart('\n'), out.toString().replace(System.lineSeparator(), "\n"))
    }

    private fun show(v: Double?): String =
        v?.let { String.format(java.util.Locale.ROOT, "%.6f", it) } ?: "nil"

    private companion object {
        const val SWIFT = """
avg=60 dur=300 rhr=60 -> 0.000000
avg=60 dur=1200 rhr=60 -> 0.000000
avg=60 dur=3600 rhr=60 -> 0.000000
avg=60 dur=7200 rhr=60 -> 0.000000
avg=80 dur=300 rhr=60 -> 0.000000
avg=80 dur=1200 rhr=60 -> 0.000000
avg=80 dur=3600 rhr=60 -> 0.000000
avg=80 dur=7200 rhr=60 -> 0.000000
avg=100 dur=300 rhr=60 -> 0.000000
avg=100 dur=1200 rhr=60 -> 0.000000
avg=100 dur=3600 rhr=60 -> 0.000000
avg=100 dur=7200 rhr=60 -> 0.000000
avg=120 dur=300 rhr=60 -> 0.000000
avg=120 dur=1200 rhr=60 -> 0.000000
avg=120 dur=3600 rhr=60 -> 0.000000
avg=120 dur=7200 rhr=60 -> 0.000000
avg=140 dur=300 rhr=60 -> 27.000000
avg=140 dur=1200 rhr=60 -> 41.810000
avg=140 dur=3600 rhr=60 -> 53.990000
avg=140 dur=7200 rhr=60 -> 61.750000
avg=160 dur=300 rhr=60 -> 31.220000
avg=160 dur=1200 rhr=60 -> 46.280000
avg=160 dur=3600 rhr=60 -> 58.530000
avg=160 dur=7200 rhr=60 -> 66.300000
avg=180 dur=300 rhr=60 -> 36.680000
avg=180 dur=1200 rhr=60 -> 51.960000
avg=180 dur=3600 rhr=60 -> 64.250000
avg=180 dur=7200 rhr=60 -> 72.040000
avg=195 dur=300 rhr=60 -> 36.680000
avg=195 dur=1200 rhr=60 -> 51.960000
avg=195 dur=3600 rhr=60 -> 64.250000
avg=195 dur=7200 rhr=60 -> 72.040000
avg=140 dur=3600 rhr=45 -> 53.990000
avg=140 dur=3600 rhr=50 -> 53.990000
avg=140 dur=3600 rhr=70 -> 46.280000
edge-dur0 -> nil
edge-avg0 -> nil
edge-maxLErhr -> nil
edge-female -> 53.990000
"""
    }
}
