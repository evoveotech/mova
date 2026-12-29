import XCTest
@testable import StrandImport
@testable import WhoopStore

/// The Muscles screen's attribution + rollup (spec 034).
///
/// The battery is the SAME one the Kotlin oracle test (`com.mova.ingest.MuscleWorkTest`) pastes as
/// its expected literal — the cases and the expected values are identical on both sides, so drift
/// is caught whichever platform moves first.
final class MuscleWorkTests: XCTestCase {

    private func row(_ ord: Int, _ exercise: String, primary: LiftMuscle? = nil,
                     secondary: [LiftMuscle] = [], w: Double? = nil, r: Int? = nil,
                     rpe: Double? = nil, warmup: Bool = false) -> LiftSetRow {
        LiftSetRow(id: "s\(ord)", deviceId: "dev", sessionId: "sess", ord: ord,
                   exercise: exercise, primaryMuscle: primary, secondaryMuscles: secondary,
                   setIndex: ord + 1, weightKg: w, reps: r, rpe: rpe, isWarmup: warmup,
                   startTs: nil, endTs: nil, restSec: nil, note: nil)
    }

    /// "chest:1.0,triceps:0.5" — the digest format the oracle battery prints, so the expectations
    /// below ARE the Kotlin test's pasted literal.
    private func fmt(_ pairs: [(muscle: LiftMuscle, credit: Double)]) -> String {
        pairs.map { "\($0.muscle.rawValue):\($0.credit)" }.joined(separator: ",")
    }

    /// Stored classification wins; inferred names expand through `MuscleGroup.liftMuscles` at full
    /// credit; secondary-only stored state is honoured at half; an unattributable name credits
    /// nothing. Verbatim expectations shared with the Kotlin twin.
    func testCreditsChain() {
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Bench Press", primary: .chest,
                                   secondaries: [.triceps, .frontDelts])),
            "chest:1.0,triceps:0.5,frontDelts:0.5")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Row", primary: .lats, secondaries: [])),
            "lats:1.0")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Whatever", primary: nil,
                                   secondaries: [.biceps, .forearms])),
            "biceps:0.5,forearms:0.5")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Bench Press", primary: nil, secondaries: [])),
            "chest:1.0,triceps:1.0")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Leg Curl", primary: nil, secondaries: [])),
            "hamstrings:1.0")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Neck Curl", primary: nil, secondaries: [])), "")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Incomprehensible", primary: nil, secondaries: [])), "")
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "Squat", primary: nil, secondaries: [])),
            "quads:1.0,glutes:1.0")
        // A stored primary repeated inside secondaries credits once.
        XCTAssertEqual(
            fmt(MuscleWork.credits(exercise: "X", primary: .triceps, secondaries: [.triceps])),
            "triceps:1.0")
    }

    /// e1RM credit goes to primary movers only — stored primary alone, or every group the name
    /// inference returns (all primaries by the table's contract).
    func testPrimaryMovers() {
        XCTAssertEqual(MuscleWork.primaryMovers(exercise: "X", primary: .glutes), [.glutes])
        XCTAssertEqual(MuscleWork.primaryMovers(exercise: "Overhead Press", primary: nil),
                       [.frontDelts, .sideDelts, .rearDelts, .triceps])
        XCTAssertEqual(MuscleWork.primaryMovers(exercise: "Neck Curl", primary: nil), [])
    }

    /// The window rollup: warm-ups and unperformed sets drop out, coverage counts what carried
    /// attribution, and each muscle's best estimate only sees the sets that moved it primarily.
    /// Expected values are verbatim from the shared oracle battery.
    func testSummarize() {
        let sets: [LiftSetRow] = [
            row(0, "Bench Press", primary: .chest, secondary: [.triceps, .frontDelts],
                w: 80, r: 8, rpe: 8),
            row(1, "Bench Press", primary: .chest, secondary: [.triceps],
                w: 90, r: 5, rpe: 9),
            row(2, "Squat", w: 100, r: 10, rpe: 7.5),              // inferred
            row(3, "Squat", w: 100, r: 3),                         // inferred, no rpe
            row(4, "Neck Curl", w: 10, r: 12),                     // unattributable
            row(5, "Barbell Curl", w: 30, r: 1),                   // inferred, reps=1 → e1rm = w
            row(6, "Warmup Set", w: 20, r: 10, warmup: true),      // skipped
            row(7, "Skipped Set", w: 60, r: 0),                    // skipped
            row(8, "No Reps Set", w: 50, r: nil),                  // performed (reps nil)
            row(9, "Heavy Single", primary: .quads, w: 140, r: 1, rpe: 10),
        ]
        let s = MuscleWork.summarize(sets)
        XCTAssertEqual(s.sets, 8)
        XCTAssertEqual(s.mappedSets, 6)
        XCTAssertEqual(s.ratedSets, 4)
        XCTAssertEqual(s.credited[.chest] ?? 0, 2.0, accuracy: 1e-9)
        XCTAssertEqual(s.credited[.triceps] ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(s.credited[.frontDelts] ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.credited[.quads] ?? 0, 3.0, accuracy: 1e-9)
        XCTAssertEqual(s.credited[.glutes] ?? 0, 2.0, accuracy: 1e-9)
        XCTAssertEqual(s.credited[.biceps] ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertNil(s.credited[.neck])
        XCTAssertEqual(s.bestOneRepMaxKg[.chest] ?? 0, 105.0, accuracy: 1e-9)
        XCTAssertEqual(s.bestOneRepMaxKg[.quads] ?? 0, 140.0, accuracy: 1e-9)
        XCTAssertEqual(s.bestOneRepMaxKg[.glutes] ?? 0, 100.0 * (1.0 + 10.0 / 30.0), accuracy: 1e-9)
        XCTAssertEqual(s.bestOneRepMaxKg[.biceps] ?? 0, 30.0, accuracy: 1e-9)
        // Triceps only ever assisted — an estimate must not land on it.
        XCTAssertNil(s.bestOneRepMaxKg[.triceps])
    }
}
