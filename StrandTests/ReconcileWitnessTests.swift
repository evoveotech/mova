import XCTest
import WhoopStore
@testable import Strand

/// Spec 036 FR-11 — the reconcile witness gate: `reconcileWorkoutHrWithTrace` skips its per-row
/// `hrWindowStats` queries when every input to the reduction is unchanged. These tests pin the
/// witness's input sensitivity: identical inputs must collide; any input the reduction actually
/// reads must move it.
final class ReconcileWitnessTests: XCTestCase {

    private func row(start: Int = 1000, end: Int = 2000, source: String = "manual",
                     avgHr: Int? = 140, strain: Double? = 8.0) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: "Run", source: source,
                   durationS: Double(end - start), energyKcal: nil, avgHr: avgHr, maxHr: nil,
                   strain: strain, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func witness(rows: [WorkoutRow], eligible: [Int], dataVersion: UInt64 = 7)
        -> UInt64 {
        Repository.reconcileWitness(
            rows: rows, eligible: eligible, dataVersion: dataVersion,
            minSamples: 60, cap: 300, deviceId: "whoop-1",
            importedIds: ["whoop-1", "my-whoop"],
            strainProfile: .init(hrMax: 190, sex: "male"), method: .edwards)
    }

    func testIdenticalInputsCollide() {
        let rows = [row(), row(start: 5000, end: 6000)]
        XCTAssertEqual(witness(rows: rows, eligible: [0, 1]),
                       witness(rows: rows, eligible: [0, 1]))
    }

    func testDataCommitReArms() {
        let rows = [row()]
        XCTAssertNotEqual(witness(rows: rows, eligible: [0], dataVersion: 7),
                          witness(rows: rows, eligible: [0], dataVersion: 8))
    }

    func testRowFieldEditReArms() {
        let a = witness(rows: [row(avgHr: 140)], eligible: [0])
        XCTAssertNotEqual(a, witness(rows: [row(avgHr: 141)], eligible: [0]))
        XCTAssertNotEqual(a, witness(rows: [row(strain: nil)], eligible: [0]))
        XCTAssertNotEqual(a, witness(rows: [row(end: 2500)], eligible: [0]))
        XCTAssertNotEqual(a, witness(rows: [row(source: "apple-health")], eligible: [0]))
        // A stored strain VALUE change is not a reduce input — the reconcile only fills nil strain
        // and never overrides a stored one — so presence is all the witness must sense.
        XCTAssertEqual(a, witness(rows: [row(strain: 9.0)], eligible: [0]))
    }

    func testRowOrderReArms() {
        let rows = [row(start: 1000, end: 2000), row(start: 5000, end: 6000)]
        XCTAssertNotEqual(witness(rows: rows, eligible: [0, 1]),
                          witness(rows: rows, eligible: [1, 0]))
    }

    func testStrainProfileAndIdsReArm() {
        let rows = [row(strain: nil)]
        let base = Repository.reconcileWitness(
            rows: rows, eligible: [0], dataVersion: 7, minSamples: 60, cap: 300,
            deviceId: "whoop-1", importedIds: ["whoop-1", "my-whoop"],
            strainProfile: nil, method: .edwards)
        XCTAssertNotEqual(base, Repository.reconcileWitness(
            rows: rows, eligible: [0], dataVersion: 7, minSamples: 60, cap: 300,
            deviceId: "whoop-1", importedIds: ["whoop-1", "my-whoop"],
            strainProfile: .init(hrMax: 190, sex: "male"), method: .edwards))
        XCTAssertNotEqual(base, Repository.reconcileWitness(
            rows: rows, eligible: [0], dataVersion: 7, minSamples: 60, cap: 300,
            deviceId: "whoop-2", importedIds: ["whoop-2", "my-whoop"],
            strainProfile: nil, method: .edwards))
        XCTAssertNotEqual(base, Repository.reconcileWitness(
            rows: rows, eligible: [0], dataVersion: 7, minSamples: 60, cap: 300,
            deviceId: "whoop-1", importedIds: ["whoop-1", "my-whoop"],
            strainProfile: nil, method: .banister))
    }
}
