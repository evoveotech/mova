import XCTest
import GRDB
@testable import Strand

/// End-to-end bridge behavior against a real SQLite database: pull upserts
/// land under camelCase columns, unknown server keys are dropped, and the
/// upload watermark advances only past rows actually shipped.
final class GrdbSyncLocalDataSourceTests: XCTestCase {

    private var db: DatabaseQueue!
    private var source: GrdbSyncLocalDataSource!

    override func setUpWithError() throws {
        db = try DatabaseQueue()
        try db.write { db in
            try db.execute(sql: """
                CREATE TABLE hrSample (deviceId TEXT NOT NULL, ts INTEGER NOT NULL, bpm INTEGER NOT NULL,
                                       PRIMARY KEY (deviceId, ts))
                """)
            try db.execute(sql: """
                CREATE TABLE dailyMetric (deviceId TEXT NOT NULL, day TEXT NOT NULL, steps INTEGER,
                                          PRIMARY KEY (deviceId, day))
                """)
            try db.execute(sql: """
                CREATE TABLE event (deviceId TEXT NOT NULL, ts INTEGER NOT NULL, kind TEXT,
                                    synced INTEGER NOT NULL DEFAULT 0,
                                    PRIMARY KEY (deviceId, ts))
                """)
        }
        source = GrdbSyncLocalDataSource(
            dbWriter: db,
            cursors: SyncCursorStore(defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!))
    }

    // MARK: - Pull (server → device)

    func testPullUpsertsUnderCamelCaseColumns() async throws {
        let pulled: [[String: Any?]] = [[
            "user_id": "u1", "device_id": "galaxy-watch", "ts": 1_700_000_000,
            "bpm": 62, "synced": 1, "server_updated_at": 1_700_000_001,
        ]]
        try await source.upsertPulledRows(table: "hr_sample", rows: pulled)

        let row = try await db.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM hrSample")
        }
        XCTAssertEqual(Self.text(row, "deviceId"), "galaxy-watch")
        XCTAssertEqual(Self.int(row, "bpm"), 62)
    }

    func testPullSkipsUnknownTableAndUnknownColumns() async throws {
        // Table absent entirely: no-op, no throw.
        try await source.upsertPulledRows(table: "nonexistent_table", rows: [["a": 1]])

        // Server sends a column the local table lacks → filtered by table_info.
        let pulled: [[String: Any?]] = [[
            "device_id": "galaxy-watch", "ts": 5, "bpm": 70, "future_col": "x",
        ]]
        try await source.upsertPulledRows(table: "hr_sample", rows: pulled)
        let count = try await db.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM hrSample") }
        XCTAssertEqual(count, 1)
    }

    // MARK: - Upload (device → server)

    func testAppendTableUploadsWatermarkAndAdvances() async throws {
        // Seed local rows at ts 1..3.
        try await db.write { db in
            for ts in 1...3 {
                try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('w', ?, 60)",
                               arguments: [ts])
            }
        }
        let rows = try await source.readDirtyRows(table: "hr_sample", limit: 100)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0]["device_id"] as? String, "w")
        XCTAssertEqual(rows[0]["bpm"] as? Int64 ?? (rows[0]["bpm"] as? Int).map(Int64.init), 60)

        await source.markSynced(table: "hr_sample", rows: rows)

        // Only rows newer than the watermark come back next pass.
        try await db.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('w', 4, 70)")
        }
        let next = try await source.readDirtyRows(table: "hr_sample", limit: 100)
        XCTAssertEqual(next.count, 1)
        XCTAssertEqual((next[0]["ts"] as? Int64) ?? (next[0]["ts"] as? Int).map(Int64.init), 4)
    }

    func testMutableTableReuploadsEverything() async throws {
        try await db.write { db in
            try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, steps) VALUES ('w', '2026-12-19', 4000)")
        }
        let first = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0]["day"] as? String, "2026-12-19")

        await source.markSynced(table: "daily_metric", rows: first)

        // Day-keyed table: no watermark — the edited row is re-shipped in full.
        try await db.write { db in
            try db.execute(sql: "UPDATE dailyMetric SET steps = 5000 WHERE deviceId = 'w'")
        }
        let second = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual((second[0]["steps"] as? Int64) ?? (second[0]["steps"] as? Int).map(Int64.init), 5000)
    }

    func testMutableTableSkipsWhenNothingChangedLocally() async throws {
        try await db.write { db in
            try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, steps) VALUES ('w', '2026-12-19', 4000)")
        }
        let first = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertEqual(first.count, 1)
        await source.markSynced(table: "daily_metric", rows: first)

        // No local write since the upload → the snapshot must not re-ship.
        let second = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertTrue(second.isEmpty)

        // A real edit re-dirties the table → it ships again.
        try await db.write { db in
            try db.execute(sql: "UPDATE dailyMetric SET steps = 9000 WHERE deviceId = 'w'")
        }
        let third = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertEqual(third.count, 1)
    }

    func testPulledRowsDontStampMutableTableDirty() async throws {
        try await db.write { db in
            try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, steps) VALUES ('w', '2026-12-19', 4000)")
        }
        let first = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        await source.markSynced(table: "daily_metric", rows: first)

        // A server-pushed row lands locally — it must NOT re-dirty the table
        // (re-uploading pulled rows is pure echo).
        try await source.upsertPulledRows(table: "daily_metric", rows: [[
            "device_id": "w", "day": "2026-12-20", "steps": 1234,
        ]])
        let second = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertTrue(second.isEmpty)
    }

    func testMutableWriteDuringUploadKeepsTableDirty() async throws {
        try await db.write { db in
            try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, steps) VALUES ('w', '2026-12-19', 4000)")
        }
        _ = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        // An edit lands BETWEEN the read and the upload completing — its
        // stamp is newer than the read's, so markSynced must NOT clear dirty.
        try await db.write { db in
            try db.execute(sql: "UPDATE dailyMetric SET steps = 7777 WHERE deviceId = 'w'")
        }
        await source.markSynced(table: "daily_metric", rows: [])
        let next = try await source.readDirtyRows(table: "daily_metric", limit: 100)
        XCTAssertEqual(next.count, 1)
    }

    func testSyncedFlagDrainsOnceAndPulledRowsDontEcho() async throws {
        // Two locally-written rows (synced defaults to 0) drain once.
        try await db.write { db in
            for ts in 1...2 {
                try db.execute(sql: "INSERT INTO event (deviceId, ts, kind) VALUES ('w', ?, 'x')",
                               arguments: [ts])
            }
        }
        let dirty = try await source.readDirtyRows(table: "event", limit: 100)
        XCTAssertEqual(dirty.count, 2)

        await source.markSynced(table: "event", rows: dirty)

        // Pulled rows land synced=1 locally — they must never echo back.
        try await source.upsertPulledRows(table: "event", rows: [[
            "device_id": "galaxy-watch", "ts": 9, "kind": "remote", "synced": 0,
        ]])
        // One genuinely new local row stays dirty.
        try await db.write { db in
            try db.execute(sql: "INSERT INTO event (deviceId, ts, kind) VALUES ('w', 10, 'y')")
        }
        let next = try await source.readDirtyRows(table: "event", limit: 100)
        XCTAssertEqual(next.count, 1)
        XCTAssertEqual((next[0]["ts"] as? Int64) ?? (next[0]["ts"] as? Int).map(Int64.init), 10)
    }

    /// Spec 036 FR-04 — `markSynced` flips the flagged rows through chunked
    /// `IN (VALUES …)` updates. 1000 rows over a 2-column pk exercises three
    /// chunks; only the marked subset may flip, and a partial mark leaves the
    /// rest dirty for the next pass.
    func testSyncedFlagBatchMarksOnlyMarkedRows() async throws {
        try await db.write { db in
            for ts in 1...1000 {
                try db.execute(sql: "INSERT INTO event (deviceId, ts, kind) VALUES ('w', ?, 'x')",
                               arguments: [ts])
            }
        }
        let dirty = try await source.readDirtyRows(table: "event", limit: 2000)
        XCTAssertEqual(dirty.count, 1000)

        // Mark the first 999 of the ts-DESC read (two full chunks + a partial
        // one) — the un-marked remainder is the oldest row, ts=1.
        let marked = Array(dirty.prefix(999))
        await source.markSynced(table: "event", rows: marked)

        let syncedCount = try await db.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM event WHERE synced = 1")
        }
        XCTAssertEqual(syncedCount, 999)

        let next = try await source.readDirtyRows(table: "event", limit: 2000)
        XCTAssertEqual(next.count, 1)
        XCTAssertEqual((next[0]["ts"] as? Int64) ?? (next[0]["ts"] as? Int).map(Int64.init), 1)
    }

    // MARK: - Row reading helpers

    private static func value(_ row: Row?, _ column: String) -> DatabaseValue? {
        row?.first { $0.0 == column }?.1
    }
    private static func text(_ row: Row?, _ column: String) -> String? {
        guard case .string(let v) = value(row, column)?.storage else { return nil }
        return v
    }
    private static func int(_ row: Row?, _ column: String) -> Int64? {
        guard case .int64(let v) = value(row, column)?.storage else { return nil }
        return v
    }
}
