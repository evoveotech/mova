import Foundation
import GRDB

// MARK: - v54 store: food log
//
// FoodStore.swift — GRDB CRUD over `foodEntry` (migration v54), what the wearer ate, entry by
// entry (spec 032 / F5-A: manual logging; catalogue, barcode and the fasting timer are spec B/C).
//
// Kotlin twin: `com.mova.data.FoodDao` + `com.mova.data.FoodStore` (entity `FoodEntry`, Room
// migration 46→47). noop_forge sources: `FoodLogStore.swift`, `FastingWindowStore.swift`.
//
// Wearer input, not a derivation: it cannot be recomputed, so it lives in the store and travels
// in the `.movabak` copy of the database. `day` is the LOGICAL day of `loggedAt` (04:00
// rollover, `LogicalDay.key`), banked at write time; the day totals are re-projected into
// `metricSeries` under `foodLogSourceId` in the SAME transaction as every change, so the totals
// and the entries cannot disagree.

/// One thing the wearer ate. The natural key (deviceId, loggedAt, name, kcal) is enforced by a
/// UNIQUE index so re-logging the same entry is idempotent; `id` is a stable client-generated
/// identifier for edit/delete-by-id and backup round-trips. `meal` nil groups the entry by its
/// time; the macro columns stay nil when unknown — unknown is not zero.
///
/// Kotlin counterpart: the `FoodEntry` Room entity in `com.mova.data`. The fork's `FoodLogEntry`
/// carries catalogue-snapshot fields (per100g/foodId/grams/brand/…) spec A does not need.
public struct FoodEntry: Equatable, Codable, Sendable {
    public var id: String
    public var deviceId: String
    /// When it was eaten (epoch seconds).
    public var loggedAt: Int
    /// The day the entry counts to: the LOGICAL day of `loggedAt` (04:00 rollover), banked at
    /// write time; never re-keyed, so each entry counts once, on one day.
    public var day: String
    /// A meal chosen by the wearer ("breakfast"/"lunch"/"dinner"/"snack"); nil groups by time.
    public var meal: String?
    public var name: String
    public var kcal: Double
    public var proteinG: Double?
    public var carbsG: Double?
    public var fatG: Double?
    /// The wearer's free text (MOVA addition — the fork keeps none; spec-A shape).
    public var note: String?
    /// How the entry was made ("manual"/"quick"/"imported") — raw string, extensible without
    /// a migration (the `labMarker.source`/`BodyWeightRow.source` idiom).
    public var origin: String
    public var createdAt: Int
    public var updatedAt: Int

    public init(id: String, deviceId: String, loggedAt: Int, day: String, meal: String? = nil,
                name: String, kcal: Double, proteinG: Double? = nil, carbsG: Double? = nil,
                fatG: Double? = nil, note: String? = nil, origin: String,
                createdAt: Int, updatedAt: Int) {
        self.id = id
        self.deviceId = deviceId
        self.loggedAt = loggedAt
        self.day = day
        self.meal = meal
        self.name = name
        self.kcal = kcal
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
        self.note = note
        self.origin = origin
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Decode a GRDB row (raw-`Row` idiom, matching `BodyWeightRow.decode`).
    /// Kotlin twin: `FoodEntry` entity decode.
    static func decode(_ row: Row) -> FoodEntry {
        FoodEntry(
            id: row["id"],
            deviceId: row["deviceId"],
            loggedAt: row["loggedAt"],
            day: row["day"],
            meal: row["meal"],
            name: row["name"],
            kcal: row["kcal"],
            proteinG: row["proteinG"],
            carbsG: row["carbsG"],
            fatG: row["fatG"],
            note: row["note"],
            origin: row["origin"],
            createdAt: row["createdAt"],
            updatedAt: row["updatedAt"]
        )
    }
}

/// One fast the wearer started (v54, schema only — the timer lands in spec C).
/// Kotlin counterpart: the `FastingWindow` Room entity in `com.mova.data`.
public struct FastingWindow: Equatable, Codable, Sendable {
    public var id: String
    public var deviceId: String
    public var startTs: Int
    /// nil while the fast runs.
    public var endTs: Int?
    public var targetMinutes: Int?
    /// The first meal logged during the fast while its question is unanswered.
    public var mealAt: Int?
    /// Whether the end-of-fast question was asked (SQLite 0/1).
    public var endAsked: Bool
    public var createdTs: Int

    public init(id: String, deviceId: String, startTs: Int, endTs: Int? = nil,
                targetMinutes: Int? = nil, mealAt: Int? = nil, endAsked: Bool = false,
                createdTs: Int) {
        self.id = id
        self.deviceId = deviceId
        self.startTs = startTs
        self.endTs = endTs
        self.targetMinutes = targetMinutes
        self.mealAt = mealAt
        self.endAsked = endAsked
        self.createdTs = createdTs
    }
}

extension WhoopStore {

    /// The constant device-id MOVA's own food entries are written under (the `mova-weight`
    /// idiom): the wearer's log is one device-independent stream.
    /// Kotlin twin: `FoodDao.FOOD_DEVICE_ID`.
    public static let foodDeviceId = "mova-food"

    /// The constant device-id the daily food totals are banked under in `metricSeries`.
    /// Kotlin twin: `FoodDao.FOOD_LOG_SOURCE_ID`.
    public static let foodLogSourceId = "food-log"

    /// The entry columns -> the metricSeries day keys they bank into. `calories_in` always
    /// banks (a logged day of 0 kcal is a real zero); the macros only when some entry knew them.
    /// Kotlin twin: `FoodDao.FOOD_LOG_DAY_KEYS`.
    public static let foodLogDayKeys: [(column: String, key: String)] = [
        ("kcal", "calories_in"), ("proteinG", "protein_g"), ("carbsG", "carbs_g"), ("fatG", "fat_g"),
    ]

    // MARK: - Entries

    /// Stores entries (new or edited) and re-banks the totals of every day they touch — the days
    /// they moved away from included — in one transaction. Returns false and writes nothing when
    /// an entry is not a real meal: a blank name, a non-finite or absurd kcal, a bad macro, or a
    /// malformed day key.
    /// Kotlin twin: `FoodDao.saveFoodEntries`.
    @discardableResult
    public func saveFoodEntries(_ entries: [FoodEntry]) async throws -> Bool {
        guard !entries.isEmpty, entries.allSatisfy(Self.isValidFoodEntry) else { return false }
        try syncWrite { db in
            var days = Set(entries.map(\.day))
            let ids = entries.map(\.id)
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            // An edit keeps the row's id but may move its day — the day it moved AWAY from needs
            // its totals re-banked too.
            days.formUnion(try String.fetchAll(db, sql: "SELECT day FROM foodEntry WHERE id IN (\(placeholders))",
                                               arguments: StatementArguments(ids)))
            for entry in entries {
                try db.execute(sql: """
                    INSERT OR REPLACE INTO foodEntry
                      (id, deviceId, loggedAt, day, meal, name, kcal, proteinG, carbsG, fatG,
                       note, origin, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        entry.id, entry.deviceId, entry.loggedAt, entry.day, entry.meal,
                        entry.name, entry.kcal, entry.proteinG, entry.carbsG, entry.fatG,
                        entry.note, entry.origin, entry.createdAt, entry.updatedAt])
            }
            for day in days { try Self.rebankFoodDay(day, in: db) }
        }
        return true
    }

    /// Removes entries and re-banks their days in one transaction. Returns the removed entries,
    /// so the caller can act on what was deleted.
    /// Kotlin twin: `FoodDao.deleteFoodEntries`.
    @discardableResult
    public func deleteFoodEntries(ids: [String]) async throws -> [FoodEntry] {
        guard !ids.isEmpty else { return [] }
        return try syncWrite { db in
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            let removed = try Row.fetchAll(db, sql: "SELECT * FROM foodEntry WHERE id IN (\(placeholders))",
                                           arguments: StatementArguments(ids)).map(FoodEntry.decode)
            try db.execute(sql: "DELETE FROM foodEntry WHERE id IN (\(placeholders))",
                           arguments: StatementArguments(ids))
            for day in Set(removed.map(\.day)) { try Self.rebankFoodDay(day, in: db) }
            return removed
        }
    }

    // MARK: - Reads

    /// Entries on days in [from, to] (lexicographic yyyy-MM-dd compare), in eating order.
    /// Kotlin twin: `FoodDao.foodEntries`.
    public func foodEntries(deviceId: String, from: String, to: String) async throws -> [FoodEntry] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM foodEntry
                WHERE deviceId = ? AND day >= ? AND day <= ?
                ORDER BY loggedAt, createdAt, id
                """, arguments: [deviceId, from, to]).map(FoodEntry.decode)
        }
    }

    /// One entry by id. Kotlin twin: `FoodDao.foodEntry`.
    public func foodEntry(id: String) async throws -> FoodEntry? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM foodEntry WHERE id = ?", arguments: [id])
                .map(FoodEntry.decode)
        }
    }

    // MARK: - Re-bank + validation (private)

    /// Sums every entry of a day into the banked totals; an empty day loses its rows.
    /// Kotlin twin: `FoodDao.rebankFoodDay`.
    static func rebankFoodDay(_ day: String, in db: Database) throws {
        let keys = foodLogDayKeys.map(\.key)
        let placeholders = Array(repeating: "?", count: keys.count).joined(separator: ",")
        var arguments: [DatabaseValueConvertible] = [foodLogSourceId, day]
        arguments.append(contentsOf: keys)
        try db.execute(sql: """
            DELETE FROM metricSeries WHERE deviceId = ? AND day = ? AND key IN (\(placeholders))
            """, arguments: StatementArguments(arguments))
        let entries = try Row.fetchAll(db, sql: "SELECT * FROM foodEntry WHERE day = ?",
                                       arguments: [day]).map(FoodEntry.decode)
        guard !entries.isEmpty else { return }
        var sums: [String: Double] = [:]
        var present: Set<String> = []
        for entry in entries {
            sums["kcal", default: 0] += entry.kcal
            present.insert("kcal")
            if let v = entry.proteinG { sums["proteinG", default: 0] += v; present.insert("proteinG") }
            if let v = entry.carbsG { sums["carbsG", default: 0] += v; present.insert("carbsG") }
            if let v = entry.fatG { sums["fatG", default: 0] += v; present.insert("fatG") }
        }
        // Calories always bank for a logged day (a logged day of only water is a real zero); the
        // macros only when some entry knew them, so an unknown stays unknown.
        let rows = foodLogDayKeys.compactMap { pair -> MetricPoint? in
            guard present.contains(pair.column) else { return nil }
            return MetricPoint(day: day, key: pair.key, value: sums[pair.column] ?? 0)
        }
        _ = try upsertMetricSeries(rows, deviceId: foodLogSourceId, in: db)
    }

    /// Whether an entry is real enough to store: a non-blank name, a finite kcal inside the
    /// plausible bound, finite non-negative macros when present, and a day key of the right shape.
    /// Kotlin twin: `FoodDao.isValidFoodEntry`.
    static func isValidFoodEntry(_ entry: FoodEntry) -> Bool {
        let nameOK = !entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let kcalOK = entry.kcal.isFinite && entry.kcal >= 0 && entry.kcal < 50_000
        let dayOK = entry.day.count == 10
        let macros = [entry.proteinG, entry.carbsG, entry.fatG].compactMap { $0 }
        return nameOK && kcalOK && dayOK
            && macros.allSatisfy { $0.isFinite && $0 >= 0 && $0 < 1_000_000 }
    }
}
