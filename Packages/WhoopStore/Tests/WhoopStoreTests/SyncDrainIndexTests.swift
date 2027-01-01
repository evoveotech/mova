import XCTest
import GRDB
@testable import WhoopStore

/// Spec 036 FR-04 — v55 adds a partial `(synced, ts) WHERE synced = 0` index to every
/// v5-flagged stream so the hosted-sync drain `WHERE synced = 0 ORDER BY ts
/// DESC` stops table-scanning the whole history. The index is partial on
/// purpose: a row leaves it the moment `markSynced` flips the flag, so its
/// steady-state cost is proportional to the dirty tail, not the table.
final class SyncDrainIndexTests: XCTestCase {

    private let flagged = ["hrSample", "rrInterval", "event", "battery",
                           "spo2Sample", "skinTempSample", "respSample", "gravitySample"]

    func testV55CreatesPartialDrainIndexOnEveryFlaggedTable() async throws {
        let store = try await WhoopStore.inMemory()
        for table in flagged {
            let names = try await store.indexNamesForTest(table: table)
            XCTAssertTrue(names.contains("idx_\(table)_syncedDrain"),
                          "\(table) missing idx_\(table)_syncedDrain")
        }
    }

    func testV55IndexIsPartial() async throws {
        let store = try await WhoopStore.inMemory()
        // sqlite_master carries the partial-index predicate — a FULL index
        // would duplicate the ts ordering of every synced row forever.
        let sql: String? = try await store.dbWriter.read { db in
            try String.fetchOne(db, sql: """
                SELECT sql FROM sqlite_master
                WHERE name = 'idx_hrSample_syncedDrain'
                """)
        }
        XCTAssertNotNil(sql)
        XCTAssertTrue(sql!.localizedCaseInsensitiveContains("WHERE synced = 0"),
                      "expected a partial index, got: \(sql ?? "nil")")
    }

    func testDrainQueryUsesTheIndex() async throws {
        let store = try await WhoopStore.inMemory()
        // Seed a handful of rows so the planner has something to plan over.
        try await store.dbWriter.write { db in
            for ts in 1...50 {
                try db.execute(
                    sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('d', ?, ?)",
                    arguments: [ts, 60 + ts])
            }
        }
        let detail = try await store.dbWriter.read { db in
            try Row.fetchAll(db, sql: """
                EXPLAIN QUERY PLAN
                SELECT * FROM hrSample WHERE synced = 0 ORDER BY ts DESC LIMIT 5
                """).map { $0["detail"] as String }.joined(separator: " ")
        }
        XCTAssertTrue(detail.contains("idx_hrSample_syncedDrain"),
                      "drain query did not use the index: \(detail)")
    }

    func testDrainIndexStillChosenAfterRowsFlip() async throws {
        // INDEXED BY cannot observe a partial index's cardinality, so assert
        // the property that matters: after every row flips to synced = 1 the
        // drain plan still resolves through the index (the dirty-tail scan),
        // and the drain returns nothing.
        let store = try await WhoopStore.inMemory()
        try await store.dbWriter.write { db in
            for ts in 1...20 {
                try db.execute(
                    sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('d', ?, ?)",
                    arguments: [ts, 60 + ts])
            }
            try db.execute(sql: "UPDATE hrSample SET synced = 1")
        }
        let detail = try await store.dbWriter.read { db in
            let plan = try Row.fetchAll(db, sql: """
                EXPLAIN QUERY PLAN
                SELECT * FROM hrSample WHERE synced = 0 ORDER BY ts DESC LIMIT 5
                """).map { $0["detail"] as String }.joined(separator: " ")
            let dirty = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM hrSample WHERE synced = 0
                """)
            return "\(plan)|dirty=\(dirty ?? -1)"
        }
        XCTAssertTrue(detail.contains("idx_hrSample_syncedDrain"),
                      "drain plan dropped the index after flips: \(detail)")
        XCTAssertTrue(detail.hasSuffix("dirty=0"))
    }
}
