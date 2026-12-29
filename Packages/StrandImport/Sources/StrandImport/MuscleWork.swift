import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - MuscleWork: the rollup the Muscles screen draws (spec 034)
//
// Turns a window of performed sets into "which muscles did the work" — credited sets per
// `LiftMuscle`, coverage (how many sets carried attribution at all), ratings coverage, and
// each muscle's best estimated one-rep max.
//
// THE ATTRIBUTION CHAIN, identical on both platforms:
//
//   1. The set's STORED classification wins — the primary credits a full set, each
//      secondary half a set (the same fractional method `LiftMetrics.muscleCounts`
//      publishes). A stored list is the user's own answer and is never second-guessed.
//   2. With no stored classification, `MuscleAttribution.muscles(for:)` infers the primary
//      movers from the exercise name; each returned group expands through
//      `MuscleGroup.liftMuscles` and credits a full set — the table's contract is that
//      everything it returns is a primary mover. This is what keeps imported sessions and
//      the Android strength log (which writes no muscle tokens today) on the map at all.
//   3. A set nothing can attribute counts toward the total and toward nothing else.
//
// Estimated one-rep max credits only PRIMARY movers — the estimate belongs to the exercise
// the set came from, and a muscle the set only assisted was not the limiting one. So a set
// with a stored classification contributes its e1RM to its primary alone; an inferred set
// contributes it to every group the table returns (all are primaries by definition).
//
// PURE — rows in, numbers out. The Kotlin twin is `com.mova.ingest.MuscleWork`, pinned to
// this file by an oracle test.

public enum MuscleWork {

    /// The muscles one performed working set credits, with each muscle's set credit.
    /// Empty for a set nothing can attribute. Warm-ups and unperformed sets are the
    /// caller's problem — pass filtered rows, or use `summarize`, which filters.
    ///
    /// The Kotlin twin is `MuscleWork.credits`.
    public static func credits(exercise: String, primary: LiftMuscle?,
                               secondaries: [LiftMuscle]) -> [(muscle: LiftMuscle, credit: Double)] {
        if let primary {
            var out: [(LiftMuscle, Double)] = [(primary, LiftMuscle.directSetCredit)]
            for m in secondaries where m != primary {
                out.append((m, LiftMuscle.indirectSetCredit))
            }
            return out
        }
        if !secondaries.isEmpty {
            // Secondaries with no primary is a degenerate stored state — honour it as
            // stored attribution rather than guessing over it.
            return secondaries.map { ($0, LiftMuscle.indirectSetCredit) }
        }
        return MuscleAttribution.muscles(for: exercise).flatMap(\.liftMuscles)
            .map { ($0, LiftMuscle.directSetCredit) }
    }

    /// The muscles a set's e1RM may be credited to — primary movers only.
    /// The Kotlin twin is `MuscleWork.primaryMovers`.
    public static func primaryMovers(exercise: String, primary: LiftMuscle?) -> [LiftMuscle] {
        if let primary { return [primary] }
        return MuscleAttribution.muscles(for: exercise).flatMap(\.liftMuscles)
    }

    /// One window's worth of muscle work, ready for the screen.
    public struct Summary: Equatable, Sendable {
        /// Performed working sets in the window.
        public let sets: Int
        /// Of those, sets that credited at least one muscle.
        public let mappedSets: Int
        /// Of those, sets that carry an RPE.
        public let ratedSets: Int
        /// Fractional sets per muscle (stored primary 1.0 / secondary 0.5; inferred 1.0).
        public let credited: [LiftMuscle: Double]
        /// Best estimated 1RM per muscle, over the sets that credit it as a primary mover.
        public let bestOneRepMaxKg: [LiftMuscle: Double]

        public init(sets: Int, mappedSets: Int, ratedSets: Int,
                    credited: [LiftMuscle: Double], bestOneRepMaxKg: [LiftMuscle: Double]) {
            self.sets = sets
            self.mappedSets = mappedSets
            self.ratedSets = ratedSets
            self.credited = credited
            self.bestOneRepMaxKg = bestOneRepMaxKg
        }
    }

    /// Roll a window of set rows up. Warm-ups and never-performed sets are excluded here
    /// too, so the figure agrees with `LiftMetrics` whether or not the caller pre-filtered.
    ///
    /// The Kotlin twin is `MuscleWork.summarize`.
    public static func summarize(_ sets: [LiftSetRow]) -> Summary {
        var credited: [LiftMuscle: Double] = [:]
        var best: [LiftMuscle: Double] = [:]
        var total = 0
        var mapped = 0
        var rated = 0
        for s in sets where !s.isWarmup && LiftMetrics.isPerformed(reps: s.reps) {
            total += 1
            if s.rpe != nil { rated += 1 }
            let pairs = credits(exercise: s.exercise, primary: s.primaryMuscle,
                                secondaries: s.secondaryMuscles)
            if !pairs.isEmpty { mapped += 1 }
            for (muscle, credit) in pairs {
                credited[muscle, default: 0] += credit
            }
            if let estimate = LiftMetrics.estimatedOneRepMaxKg(weightKg: s.weightKg, reps: s.reps) {
                for m in primaryMovers(exercise: s.exercise, primary: s.primaryMuscle) {
                    if estimate > (best[m] ?? 0) { best[m] = estimate }
                }
            }
        }
        return Summary(sets: total, mappedSets: mapped, ratedSets: rated,
                       credited: credited, bestOneRepMaxKg: best)
    }
}
