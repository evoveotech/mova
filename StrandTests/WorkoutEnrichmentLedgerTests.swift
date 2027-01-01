import XCTest
@testable import Strand
import WhoopStore

/// 036/FR-07: the enrichment-ledger skip must answer "reuse" only when BOTH the recorded
/// signature matches AND a stored row survives under the natural key — the two conditions that
/// keep the ledger from hiding edited or deleted workouts.
final class WorkoutEnrichmentLedgerTests: XCTestCase {

    private func row(startTs: Int = 1_000, sport: String = "run") -> WorkoutRow {
        WorkoutRow(startTs: startTs, endTs: 1_900, sport: sport, source: "apple-health",
                   durationS: 900, energyKcal: 420, avgHr: 141, maxHr: 176, strain: 8.2,
                   distanceM: 5_000, zonesJSON: nil, notes: nil, steps: 6_100)
    }

    func testSignatureIsDeterministic() {
        let a = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                  energyKcal: 420, distanceM: 5_000, sport: "run")
        let b = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                  energyKcal: 420, distanceM: 5_000, sport: "run")
        XCTAssertEqual(a, b)
        XCTAssertFalse(a.isEmpty)
    }

    func testSignatureMovesWhenAnyCheapFieldMoves() {
        let base = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                     energyKcal: 420, distanceM: 5_000, sport: "run")
        let variants = [
            WorkoutEnrichmentLedger.signature(startTs: 1_001, endTs: 1_900, durationS: 900,
                                              energyKcal: 420, distanceM: 5_000, sport: "run"),
            WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_901, durationS: 900,
                                              energyKcal: 420, distanceM: 5_000, sport: "run"),
            WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 901,
                                              energyKcal: 420, distanceM: 5_000, sport: "run"),
            WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                              energyKcal: 421, distanceM: 5_000, sport: "run"),
            WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                              energyKcal: 420, distanceM: 5_001, sport: "run"),
            WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                              energyKcal: 420, distanceM: 5_000, sport: "walk"),
        ]
        for v in variants { XCTAssertNotEqual(v, base) }
    }

    func testSignatureSeparatesMissingFromZero() {
        // The bridge encodes "no quantity" as -1; a real 0 must not collide with it.
        let missing = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                        energyKcal: -1, distanceM: -1, sport: "run")
        let zero = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                     energyKcal: 0, distanceM: 0, sport: "run")
        XCTAssertNotEqual(missing, zero)
    }

    func testReusableRowOnSignatureHitWithStoredRow() {
        let stored = row()
        let key = WorkoutEnrichmentLedger.naturalKey(startTs: stored.startTs, sport: stored.sport)
        let sig = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                    energyKcal: 420, distanceM: 5_000, sport: "run")
        let reused = WorkoutEnrichmentLedger.reusableRow(
            uuid: "u1", signature: sig, ledger: ["u1": sig],
            storedByKey: [key: stored], naturalKey: key)
        XCTAssertEqual(reused, stored)
    }

    func testSignatureMissReEnriches() {
        // An Apple-Health-side edit moved a cheap field: same uuid, different signature.
        let stored = row()
        let key = WorkoutEnrichmentLedger.naturalKey(startTs: stored.startTs, sport: stored.sport)
        let stale = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_800, durationS: 800,
                                                      energyKcal: 400, distanceM: 4_800, sport: "run")
        let current = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                        energyKcal: 420, distanceM: 5_000, sport: "run")
        XCTAssertNil(WorkoutEnrichmentLedger.reusableRow(
            uuid: "u1", signature: current, ledger: ["u1": stale],
            storedByKey: [key: stored], naturalKey: key))
    }

    func testLedgerHitWithoutStoredRowReEnriches() {
        // Row deleted underneath (or store read failed): the map must not hide the workout.
        let sig = WorkoutEnrichmentLedger.signature(startTs: 1_000, endTs: 1_900, durationS: 900,
                                                    energyKcal: 420, distanceM: 5_000, sport: "run")
        XCTAssertNil(WorkoutEnrichmentLedger.reusableRow(
            uuid: "u1", signature: sig, ledger: ["u1": sig],
            storedByKey: [:],
            naturalKey: WorkoutEnrichmentLedger.naturalKey(startTs: 1_000, sport: "run")))
    }

    func testNaturalKeyDistinguishesSportAtSameStart() {
        XCTAssertNotEqual(WorkoutEnrichmentLedger.naturalKey(startTs: 1_000, sport: "run"),
                          WorkoutEnrichmentLedger.naturalKey(startTs: 1_000, sport: "walk"))
    }
}
