import XCTest
import GRDB
@testable import WhoopStore

/// Spec 031 — `bodyWeightEntry` (v53) + `BodyWeightStore` ops. Mirrors the Kotlin
/// `BodyWeightStoreTest` cases: additive migration, idempotent natural-key upsert,
/// latest-per-day `mova-weight` projection, delete/replace re-projection.
final class BodyWeightStoreTests: XCTestCase {

    // MARK: - v53 migration (additive: new table + indexes, nothing else dropped)

    func testV53CreatesBodyWeightTable() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("bodyWeightEntry"))

        let pk = try await store.primaryKeyColumns("bodyWeightEntry")
        XCTAssertEqual(pk, ["id"])

        let cols = try await store.columnNamesForTest(table: "bodyWeightEntry")
        for c in ["id", "deviceId", "day", "takenAt", "weightKg", "source", "note", "waterMark"] {
            XCTAssertTrue(cols.contains(c), "bodyWeightEntry missing column \(c)")
        }
    }

    func testV53CreatesIndexes() async throws {
        let store = try await WhoopStore.inMemory()
        let names = try await store.indexNamesForTest(table: "bodyWeightEntry")
        XCTAssertTrue(names.contains("idx_bodyWeightEntry_natural"))
        XCTAssertTrue(names.contains("idx_bodyWeightEntry_device_takenAt"))
    }

    func testV53IsAdditive() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        for t in ["device", "hrSample", "sleepSession", "dailyMetric", "metricSeries",
                  "labMarker", "scheduledSession"] {
            XCTAssertTrue(tables.contains(t), "v53 must not drop \(t)")
        }
    }

    // MARK: - helpers

    private func mk(
        id: String, day: String, takenAt: Int, kg: Double,
        source: String = "manual", note: String? = nil,
        waterMark: BodyWeightRow.WaterMark? = nil,
        deviceId: String = "my-whoop"
    ) -> BodyWeightRow {
        BodyWeightRow(id: id, deviceId: deviceId, day: day, takenAt: takenAt,
                      weightKg: kg, source: source, note: note, waterMark: waterMark)
    }

    private func projected(_ store: WhoopStore) async throws -> [(day: String, value: Double)] {
        let pts = try await store.metricSeries(deviceId: WhoopStore.movaWeightSourceId,
                                               key: "weight",
                                               from: "0000-01-01", to: "9999-12-31")
        return pts.map { ($0.day, $0.value) }
    }

    // MARK: - upsert + reads

    func testUpsertAndReads() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertBodyWeights([
            mk(id: "a", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4),
            mk(id: "b", day: "2026-03-10", takenAt: 1_741_600_000, kg: 81.1),
            mk(id: "c", day: "2026-02-10", takenAt: 1_739_000_000, kg: 81.8),
        ])

        let all = try await store.bodyWeights(deviceId: "my-whoop")
        XCTAssertEqual(all.map(\.takenAt), [1_736_500_000, 1_739_000_000, 1_741_600_000],
                       "oldest first")

        let ranged = try await store.bodyWeightsInRange(deviceId: "my-whoop",
                                                 from: "2026-02-01", to: "2026-03-01")
        XCTAssertEqual(ranged.map(\.id), ["c"])

        let latest = try await store.bodyWeights(deviceId: "my-whoop")
            .max(by: { $0.takenAt < $1.takenAt })
        XCTAssertEqual(latest?.id, "b")
    }

    // MARK: - idempotent by natural key (re-log does not duplicate)

    func testUpsertIdempotentByNaturalKey() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertBodyWeights([
            mk(id: "a", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4),
        ])
        // Same (deviceId, takenAt, source) but a fresh id + new value → UPDATE, not insert.
        try await store.upsertBodyWeights([
            mk(id: "different-id", day: "2026-01-10", takenAt: 1_736_500_000, kg: 81.9),
        ])

        let all = try await store.bodyWeights(deviceId: "my-whoop")
        XCTAssertEqual(all.count, 1, "same natural key must not duplicate")
        XCTAssertEqual(all[0].weightKg, 81.9, "conflict updates value in place")
    }

    // MARK: - projection into metricSeries under mova-weight

    func testWriteProjectsLatestPerDayToMetricSeries() async throws {
        let store = try await WhoopStore.inMemory()
        // Two weigh-ins on the SAME day — the later takenAt must win in the projection.
        try await store.upsertBodyWeights([
            mk(id: "a", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4),
            mk(id: "b", day: "2026-01-10", takenAt: 1_736_590_000, kg: 83.0),
            mk(id: "c", day: "2026-03-10", takenAt: 1_741_600_000, kg: 81.0),
        ])

        let proj = try await projected(store)
        XCTAssertEqual(proj.map(\.day), ["2026-01-10", "2026-03-10"])
        XCTAssertEqual(proj.map(\.value), [83.0, 81.0], "latest-takenAt-per-day wins")
    }

    func testDeleteReprojectsDay() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertBodyWeights([
            mk(id: "a", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4),
            mk(id: "b", day: "2026-01-10", takenAt: 1_736_590_000, kg: 83.0),
        ])
        // Delete the later one — the day re-projects to the remaining 82.4.
        let removedB = try await store.deleteBodyWeight(id: "b")
        XCTAssertTrue(removedB)
        var proj = try await projected(store)
        XCTAssertEqual(proj.map(\.value), [82.4])
        // Delete the last weigh-in — the projected cell disappears too.
        let removedA = try await store.deleteBodyWeight(id: "a")
        XCTAssertTrue(removedA)
        proj = try await projected(store)
        XCTAssertTrue(proj.isEmpty, "a removed last weigh-in leaves no stale projection")
        let removedGhost = try await store.deleteBodyWeight(id: "a")
        XCTAssertFalse(removedGhost, "unknown id deletes nothing")
    }

    func testReplaceMovesDayAndReprojectsBoth() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertBodyWeights([
            mk(id: "a", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4),
            mk(id: "b", day: "2026-01-12", takenAt: 1_736_700_000, kg: 82.0),
        ])
        // Edit "a" onto 2026-01-11 — old day must lose its projection, new day gains one.
        let old = try await store.replaceBodyWeight(
            id: "a",
            with: mk(id: "a", day: "2026-01-11", takenAt: 1_736_600_000, kg: 82.2))
        XCTAssertEqual(old?.day, "2026-01-10")

        let proj = try await projected(store)
        XCTAssertEqual(proj.map(\.day), ["2026-01-11", "2026-01-12"],
                       "the vacated day no longer projects")
        XCTAssertEqual(proj.map(\.value), [82.2, 82.0])
    }

    func testReplaceUnknownIdWritesNothing() async throws {
        let store = try await WhoopStore.inMemory()
        let old = try await store.replaceBodyWeight(
            id: "ghost", with: mk(id: "g", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4))
        XCTAssertNil(old)
        let remaining = try await store.bodyWeights(deviceId: "my-whoop")
        XCTAssertTrue(remaining.isEmpty)
        let proj = try await projected(store)
        XCTAssertTrue(proj.isEmpty)
    }

    // MARK: - waterMark / note round-trip

    func testWaterMarkAndNoteRoundTrip() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertBodyWeights([
            mk(id: "a", day: "2026-01-10", takenAt: 1_736_500_000, kg: 82.4,
               note: "post-holiday", waterMark: .saltyOrParty),
        ])
        let rows = try await store.bodyWeights(deviceId: "my-whoop")
        let row = rows.first
        XCTAssertEqual(row?.note, "post-holiday")
        XCTAssertEqual(row?.waterMark, .saltyOrParty)
    }
}
