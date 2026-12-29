import XCTest
import GRDB
@testable import WhoopStore

/// Spec 032 — `foodEntry`/`fastingWindow` (v54) + `FoodStore` ops. Mirrors the Kotlin
/// `FoodStoreTest` cases: additive migration, idempotent natural-key re-log, the `food-log`
/// `metricSeries` re-bank (day-move rebanks both days, delete empties the day, calories bank
/// even as 0, macros only when known), `isValid` rejections.
final class FoodLogStoreTests: XCTestCase {

    // MARK: - v54 migration (additive: two new tables + indexes, nothing else dropped)

    func testV54CreatesFoodTables() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("foodEntry"))
        XCTAssertTrue(tables.contains("fastingWindow"))

        let foodPk = try await store.primaryKeyColumns("foodEntry")
        let fastPk = try await store.primaryKeyColumns("fastingWindow")
        XCTAssertEqual(foodPk, ["id"])
        XCTAssertEqual(fastPk, ["id"])

        let foodCols = try await store.columnNamesForTest(table: "foodEntry")
        for c in ["id", "deviceId", "loggedAt", "day", "meal", "name", "kcal",
                  "proteinG", "carbsG", "fatG", "note", "origin", "createdAt", "updatedAt"] {
            XCTAssertTrue(foodCols.contains(c), "foodEntry missing column \(c)")
        }
        let fastCols = try await store.columnNamesForTest(table: "fastingWindow")
        for c in ["id", "deviceId", "startTs", "endTs", "targetMinutes", "mealAt",
                  "endAsked", "createdTs"] {
            XCTAssertTrue(fastCols.contains(c), "fastingWindow missing column \(c)")
        }
    }

    func testV54CreatesIndexes() async throws {
        let store = try await WhoopStore.inMemory()
        let foodIdx = try await store.indexNamesForTest(table: "foodEntry")
        XCTAssertTrue(foodIdx.contains("idx_foodEntry_natural"))
        XCTAssertTrue(foodIdx.contains("idx_foodEntry_device_day"))
        let fastIdx = try await store.indexNamesForTest(table: "fastingWindow")
        XCTAssertTrue(fastIdx.contains("idx_fastingWindow_startTs"))
    }

    func testV54IsAdditive() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        for t in ["device", "hrSample", "sleepSession", "dailyMetric", "metricSeries",
                  "labMarker", "scheduledSession", "bodyWeightEntry"] {
            XCTAssertTrue(tables.contains(t), "v54 must not drop \(t)")
        }
    }

    // MARK: - helpers

    private func mk(
        id: String, day: String, loggedAt: Int, kcal: Double, name: String? = nil,
        meal: String? = nil, proteinG: Double? = nil, carbsG: Double? = nil,
        fatG: Double? = nil, note: String? = nil,
        deviceId: String = WhoopStore.foodDeviceId
    ) -> FoodEntry {
        FoodEntry(id: id, deviceId: deviceId, loggedAt: loggedAt, day: day, meal: meal,
                  name: name ?? id, kcal: kcal, proteinG: proteinG, carbsG: carbsG,
                  fatG: fatG, note: note, origin: "quick", createdAt: 1, updatedAt: 1)
    }

    private func banked(_ store: WhoopStore, day: String) async throws -> [String: Double] {
        var out: [String: Double] = [:]
        for pair in WhoopStore.foodLogDayKeys {
            if let p = try await store.metricSeries(deviceId: WhoopStore.foodLogSourceId,
                                                    key: pair.key, from: day, to: day).first {
                out[pair.key] = p.value
            }
        }
        return out
    }

    // MARK: - ops

    func testSaveAndReadInEatingOrder() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFoodEntries([
            mk(id: "c", day: "2026-12-28", loggedAt: 1_800_000_300, kcal: 50),
            mk(id: "a", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 200),
            mk(id: "b", day: "2026-12-28", loggedAt: 1_800_000_200, kcal: 300),
        ])
        let entries = try await store.foodEntries(deviceId: WhoopStore.foodDeviceId,
                                                  from: "2026-12-28", to: "2026-12-28")
        XCTAssertEqual(entries.map(\.id), ["a", "b", "c"])
    }

    func testSaveRebanksDayTotals() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFoodEntries([
            mk(id: "a", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 240, proteinG: 12),
            mk(id: "b", day: "2026-12-28", loggedAt: 1_800_000_200, kcal: 600),
        ])
        let bankedDay = try await banked(store, day: "2026-12-28")
        XCTAssertEqual(bankedDay, ["calories_in": 840, "protein_g": 12])
    }

    func testRebankAlwaysBanksCaloriesEvenZero() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFoodEntries([
            mk(id: "a", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 0)])
        let bankedDay = try await banked(store, day: "2026-12-28")
        XCTAssertEqual(bankedDay, ["calories_in": 0])
    }

    func testEditMovingDayRebanksBothDays() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFoodEntries([
            mk(id: "a", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 200),
            mk(id: "b", day: "2026-12-28", loggedAt: 1_800_000_200, kcal: 300),
        ])
        let fetched = try await store.foodEntry(id: "a")
        var moved = try XCTUnwrap(fetched)
        moved.day = "2026-12-29"
        moved.updatedAt = 2
        try await store.saveFoodEntries([moved])
        let b28 = try await banked(store, day: "2026-12-28")
        let b29 = try await banked(store, day: "2026-12-29")
        XCTAssertEqual(b28, ["calories_in": 300])
        XCTAssertEqual(b29, ["calories_in": 200])
    }

    func testDeleteRebanksAndEmptiesTheDay() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFoodEntries([
            mk(id: "a", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 200),
            mk(id: "b", day: "2026-12-28", loggedAt: 1_800_000_200, kcal: 300),
        ])
        let removed = try await store.deleteFoodEntries(ids: ["a", "b"])
        XCTAssertEqual(removed.count, 2)
        let bankedDay = try await banked(store, day: "2026-12-28")
        XCTAssertEqual(bankedDay, [:])
    }

    func testInvalidEntriesWriteNothing() async throws {
        let store = try await WhoopStore.inMemory()
        for bad in [
            mk(id: "blank", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 100, name: "   "),
            mk(id: "negkcal", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: -5),
            mk(id: "hugekcal", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 50_000),
            mk(id: "nankcal", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: .nan),
            mk(id: "badday", day: "2026-12-8", loggedAt: 1_800_000_100, kcal: 100),
            mk(id: "badmacro", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 100,
               proteinG: .infinity),
        ] {
            let saved = try await store.saveFoodEntries([bad])
            XCTAssertFalse(saved, "\(bad.id) must be rejected")
        }
        let all = try await store.foodEntries(deviceId: WhoopStore.foodDeviceId,
                                              from: "2000-01-01", to: "2999-01-01")
        XCTAssertTrue(all.isEmpty)
        let bankedDay = try await banked(store, day: "2026-12-28")
        XCTAssertEqual(bankedDay, [:])
    }

    func testRelogIsIdempotentByNaturalKey() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFoodEntries([
            mk(id: "x", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 600, name: "Canteen")])
        // The same food re-logged under a fresh id updates, never duplicates.
        try await store.saveFoodEntries([
            mk(id: "y", day: "2026-12-28", loggedAt: 1_800_000_100, kcal: 600, name: "Canteen")])
        let entries = try await store.foodEntries(deviceId: WhoopStore.foodDeviceId,
                                                  from: "2026-12-28", to: "2026-12-28")
        XCTAssertEqual(entries.map(\.id), ["y"])
        let bankedDay = try await banked(store, day: "2026-12-28")
        XCTAssertEqual(bankedDay, ["calories_in": 600])
    }
}
