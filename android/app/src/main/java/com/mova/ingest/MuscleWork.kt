package com.mova.ingest

import com.mova.analytics.LiftMetrics
import com.mova.data.LiftMuscle

// MARK: - MuscleWork: the rollup the Muscles screen draws (spec 034)
//
// Kotlin twin of `Packages/StrandImport/Sources/StrandImport/MuscleWork.swift`, pinned to
// it by `MuscleWorkTest`'s oracle battery.
//
// Turns a window of performed sets into "which muscles did the work" — credited sets per
// LiftMuscle, coverage, ratings coverage, and each muscle's best estimated one-rep max.
//
// THE ATTRIBUTION CHAIN, identical on both platforms:
//   1. The set's STORED classification wins — primary credits a full set, each secondary
//      half a set (the fractional method `LiftMetrics.muscleCounts` publishes).
//   2. With no stored classification, `MuscleAttribution.muscles` infers the primary
//      movers from the exercise name; each returned group expands through
//      `MuscleGroup.liftMuscles` and credits a full set — the table's contract is that
//      everything it returns is a primary mover. This is what keeps imported sessions and
//      the strength-plan log (which writes no muscle tokens today) on the map at all.
//   3. A set nothing can attribute counts toward the total and toward nothing else.
//
// Estimated one-rep max credits only PRIMARY movers — the estimate belongs to the
// exercise the set came from, and a muscle the set only assisted was not the limiting one.

object MuscleWork {

    /**
     * The muscles one performed working set credits, with each muscle's set credit.
     * Empty for a set nothing can attribute. Warm-ups and unperformed sets are the
     * caller's problem — pass filtered rows, or use [summarize], which filters.
     *
     * The Swift twin is `MuscleWork.credits`.
     */
    fun credits(
        exercise: String,
        primary: LiftMuscle?,
        secondaries: List<LiftMuscle>,
    ): List<Pair<LiftMuscle, Double>> {
        if (primary != null) {
            val out = ArrayList<Pair<LiftMuscle, Double>>()
            out.add(primary to LiftMuscle.directSetCredit)
            for (m in secondaries) {
                if (m != primary) out.add(m to LiftMuscle.indirectSetCredit)
            }
            return out
        }
        if (secondaries.isNotEmpty()) {
            // Secondaries with no primary is a degenerate stored state — honour it as
            // stored attribution rather than guessing over it.
            return secondaries.map { it to LiftMuscle.indirectSetCredit }
        }
        return MuscleAttribution.muscles(exercise)
            .flatMap { it.liftMuscles }
            .map { it to LiftMuscle.directSetCredit }
    }

    /**
     * The muscles a set's e1RM may be credited to — primary movers only.
     * The Swift twin is `MuscleWork.primaryMovers`.
     */
    fun primaryMovers(exercise: String, primary: LiftMuscle?): List<LiftMuscle> {
        if (primary != null) return listOf(primary)
        return MuscleAttribution.muscles(exercise).flatMap { it.liftMuscles }
    }

    /** One window's worth of muscle work, ready for the screen. */
    data class Summary(
        /** Performed working sets in the window. */
        val sets: Int,
        /** Of those, sets that credited at least one muscle. */
        val mappedSets: Int,
        /** Of those, sets that carry an RPE. */
        val ratedSets: Int,
        /** Fractional sets per muscle (stored 1.0/0.5; inferred 1.0). */
        val credited: Map<LiftMuscle, Double>,
        /** Best estimated 1RM per muscle, over the sets that credit it as a primary mover. */
        val bestOneRepMaxKg: Map<LiftMuscle, Double>,
    )

    /**
     * Roll a window of set rows up. Warm-ups and never-performed sets are excluded here
     * too, so the figure agrees with `LiftMetrics` whether or not the caller pre-filtered.
     *
     * The Swift twin is `MuscleWork.summarize`.
     */
    fun summarize(sets: List<LiftMetrics.Row>): Summary {
        val credited = LinkedHashMap<LiftMuscle, Double>()
        val best = LinkedHashMap<LiftMuscle, Double>()
        var total = 0
        var mapped = 0
        var rated = 0
        for (s in sets) {
            if (s.isWarmup || !LiftMetrics.isPerformed(s.reps)) continue
            total += 1
            if (s.rpe != null) rated += 1
            val pairs = credits(s.exercise, s.primaryMuscle, s.secondaryMuscles)
            if (pairs.isNotEmpty()) mapped += 1
            for ((muscle, credit) in pairs) {
                credited[muscle] = (credited[muscle] ?: 0.0) + credit
            }
            val estimate = LiftMetrics.estimatedOneRepMaxKg(s.weightKg, s.reps)
            if (estimate != null) {
                for (m in primaryMovers(s.exercise, s.primaryMuscle)) {
                    if (estimate > (best[m] ?: 0.0)) best[m] = estimate
                }
            }
        }
        return Summary(
            sets = total,
            mappedSets = mapped,
            ratedSets = rated,
            credited = credited,
            bestOneRepMaxKg = best,
        )
    }
}
