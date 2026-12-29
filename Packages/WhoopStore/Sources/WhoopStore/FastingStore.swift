import Foundation
import GRDB

// MARK: - v54 store: fasting windows
//
// FastingStore.swift — GRDB CRUD over `fastingWindow` (migration v54), the fasts the wearer
// started (spec 033 / F5-B: schema + sync shipped in spec 032).
//
// Kotlin twin: `com.mova.data.FoodDao` + the `FastingWindow` Room entity. noop_forge
// sources: `FastingWindowStore.swift`.
//
// Wearer input, not a derivation: it cannot be recomputed, so it lives in the store and
// travels in the `.movabak` copy of the database. The store keeps rows only — when a fast may
// start, how it ends after a meal and what is shown is `FastingTimer` (StrandAnalytics).

/// One fast the wearer started. `id` is a stable client-generated identifier for
/// delete-by-id, backup round-trips and sync; the wearer-entered rows are written under the
/// constant `WhoopStore.fastingDeviceId` (the `mova-weight`/`mova-food` idiom — one
/// device-independent stream).
///
/// Kotlin counterpart: the `FastingWindow` Room entity in `com.mova.data`. The fork's
/// `FastingWindow` carries no `deviceId`; MOVA's schema (v54) does.
public struct FastingWindow: Equatable, Codable, Sendable {
    public var id: String
    public var deviceId: String
    public var startTs: Int
    /// nil while the fast runs.
    public var endTs: Int?
    /// The length aimed for, in minutes; nil for a fast without one.
    public var targetMinutes: Int?
    /// The first meal logged during the fast while its question is unanswered.
    public var mealAt: Int?
    /// Whether the wearer was asked if the meal ends the fast. Asked once per fast
    /// (SQLite 0/1).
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

    /// Decode a GRDB row (raw-`Row` idiom, matching `FoodEntry.decode`); Room
    /// materialises the `FastingWindow` entity on the Kotlin side.
    static func decode(_ row: Row) -> FastingWindow {
        FastingWindow(
            id: row["id"],
            deviceId: row["deviceId"],
            startTs: row["startTs"],
            endTs: row["endTs"],
            targetMinutes: row["targetMinutes"],
            mealAt: row["mealAt"],
            endAsked: (row["endAsked"] as Int?) == 1,
            createdTs: row["createdTs"]
        )
    }
}

extension WhoopStore {

    /// The constant device-id MOVA's own fasting windows are written under (the `mova-food`
    /// idiom): the wearer's fasts are one device-independent stream.
    /// Kotlin twin: `FoodDao.FASTING_DEVICE_ID`.
    public static let fastingDeviceId = "mova-fasting"

    // MARK: - Reads

    /// The wearer's fast that runs now, if any: the latest one without an end.
    /// Kotlin twin: `FoodDao.runningFast`.
    public func runningFast(deviceId: String = fastingDeviceId) async throws -> FastingWindow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: """
                SELECT * FROM fastingWindow WHERE deviceId = ? AND endTs IS NULL
                ORDER BY startTs DESC LIMIT 1
                """, arguments: [deviceId]).map(FastingWindow.decode)
        }
    }

    /// The wearer's fasts that ended from `from` through `to` (unix seconds), newest first. A
    /// running fast is not among them. Kotlin twin: `FoodDao.endedFasts`.
    public func endedFasts(deviceId: String = fastingDeviceId,
                           from: Int, to: Int) async throws -> [FastingWindow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM fastingWindow
                WHERE deviceId = ? AND endTs IS NOT NULL AND endTs >= ? AND endTs <= ?
                ORDER BY endTs DESC
                """, arguments: [deviceId, from, to]).map(FastingWindow.decode)
        }
    }

    /// The wearer's fast most recently started, running or ended: what the next fast offers
    /// as its length. Kotlin twin: `FoodDao.latestFast`.
    public func latestFast(deviceId: String = fastingDeviceId) async throws -> FastingWindow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: """
                SELECT * FROM fastingWindow WHERE deviceId = ? ORDER BY startTs DESC LIMIT 1
                """, arguments: [deviceId]).map(FastingWindow.decode)
        }
    }

    // MARK: - Writes

    /// Writes `window`, replacing the row with the same id.
    /// Kotlin twin: `FoodDao.saveFastingWindow`.
    public func saveFastingWindow(_ window: FastingWindow) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO fastingWindow
                  (id, deviceId, startTs, endTs, targetMinutes, mealAt, endAsked, createdTs)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    window.id, window.deviceId, window.startTs, window.endTs,
                    window.targetMinutes, window.mealAt, window.endAsked ? 1 : 0,
                    window.createdTs])
        }
    }

    /// Removes the fast with `id`. True when a row went.
    /// Kotlin twin: `FoodDao.deleteFastingWindow`.
    @discardableResult
    public func deleteFastingWindow(id: String) async throws -> Bool {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM fastingWindow WHERE id = ?", arguments: [id])
            return db.changesCount > 0
        }
    }
}
