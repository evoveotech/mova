import Foundation
import GRDB

/// Generic `SyncLocalDataSource` over the on-device GRDB database. The server
/// mirrors the mobile schema with snake_case names, so bridging is mechanical:
/// `SyncNameMap` converts names, `PRAGMA table_info` whitelists columns to
/// whatever actually exists locally (schema drift safe — unknown server keys
/// like `synced`/`server_updated_at` are dropped, missing local columns just
/// narrow the row), and `INSERT OR REPLACE` upserts on the mirrored natural
/// keys.
///
/// Upload strategy:
/// - **Tables with a `synced` flag** (the stream tables, e.g. `hrSample`):
///   drain `WHERE synced = 0` — the flag migration v5 added for exactly this.
///   Rows pulled from the server land `synced = 1` so they never echo back.
/// - **Other append tables** (a `ts`/`startTs` column but no `synced`):
///   watermark upload — only rows newer than the last uploaded timestamp.
/// - **Declared-mutable tables** (`SyncStreams.mutable`): full re-upload
///   each pass, even when they carry a ts-shaped column. Rows get *edited*
///   (a watermark would silently miss an edited yesterday), and the server
///   upserts on the natural key anyway.
///
/// Rows a table can't accept (NOT NULL column absent from the payload) fail
/// inside the coordinator's per-table catch and surface as sync errors — one
/// bad table never blocks the rest.
final class GrdbSyncLocalDataSource: SyncLocalDataSource {
    private let dbWriter: any DatabaseWriter
    private let cursors: SyncCursorStore

    init(dbWriter: any DatabaseWriter, cursors: SyncCursorStore = SyncCursorStore()) {
        self.dbWriter = dbWriter
        self.cursors = cursors
    }

    // MARK: - Upload

    func readDirtyRows(table: String, limit: Int) async throws -> [[String: Any?]] {
        let mobile = SyncNameMap.mobileTable(table)
        let info = try await tableInfo(mobile)
        guard !info.columns.isEmpty else { return [] }

        if info.hasSynced {
            // Newest-first: a rate/quota-limited pass always lands the recent
            // tail before older history. Order is not load-bearing — the flag
            // drains `synced = 0` rows regardless (see migration v5).
            let order = info.columns.first(where: { Self.watermarkColumns.contains($0.name) }).map { " ORDER BY \"\($0.name)\" DESC" } ?? ""
            let raw = try await dbWriter.read { db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM \"\(mobile)\" WHERE synced = 0\(order) LIMIT ?",
                    arguments: [limit]
                )
            }
            return raw.map { SyncNameMap.toWireRow(dictionary(from: $0)) }
        }

        // Declared-mutable tables skip the watermark path even when they
        // carry a ts-shaped column (sleepSession.startTs, workout.startTs,
        // liftSet.endTs, labMarker.takenAt): rows get EDITED, and a watermark
        // only ever ships rows newer than last time, so an edited yesterday
        // would silently never re-upload. The coordinator gives them one
        // capped read per pass.
        if !SyncStreams.mutable.contains(table),
           let watermarkColumn = info.columns.first(where: { Self.watermarkColumns.contains($0.name) }) {
            let raw = try await dbWriter.read { [cursors] db in
                try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM \"\(mobile)\" WHERE \"\(watermarkColumn.name)\" > ? ORDER BY \"\(watermarkColumn.name)\" LIMIT ?",
                    arguments: [cursors.getUploadWatermark(table), limit]
                )
            }
            return raw.map { SyncNameMap.toWireRow(dictionary(from: $0)) }
        }

        // Mutable/day-keyed table: re-upload everything (small, edit-safe).
        // Newest-first where a day key exists, so a capped read still covers
        // the recent days instead of an arbitrary insertion-order slice.
        let order = info.columns.contains(where: { $0.name == "day" }) ? " ORDER BY \"day\" DESC" : ""
        let raw = try await dbWriter.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \"\(mobile)\"\(order) LIMIT ?", arguments: [limit])
        }
        return raw.map { SyncNameMap.toWireRow(dictionary(from: $0)) }
    }

    func markSynced(table: String, rows: [[String: Any?]]) async {
        let mobile = SyncNameMap.mobileTable(table)
        guard let info = try? await tableInfo(mobile) else { return }

        if info.hasSynced {
            // Flip the dirty flag on exactly the uploaded rows (matched by
            // primary key). `IS ?` keeps the comparison NULL-safe.
            let pk = info.pkColumns
            guard !pk.isEmpty else { return }
            let whereClause = pk.map { "\"\($0)\" IS ?" }.joined(separator: " AND ")
            try? await dbWriter.write { db in
                for row in rows {
                    let args: [DatabaseValueConvertible?] = pk.map {
                        Self.convert(row[SyncNameMap.camelToSnake($0)] ?? nil)
                    }
                    try db.execute(
                        sql: "UPDATE \"\(mobile)\" SET synced = 1 WHERE \(whereClause)",
                        arguments: StatementArguments(args)
                    )
                }
            }
            return
        }

        // Watermark-driven append streams are the only other kind with a
        // cursor to advance; declared-mutable tables take the full-upload
        // path above, so no watermark applies to them.
        guard !SyncStreams.mutable.contains(table),
              let watermarkColumn = info.columns.first(where: { Self.watermarkColumns.contains($0.name) }) else { return }
        let wire = SyncNameMap.camelToSnake(watermarkColumn.name)
        var max: Int64 = cursors.getUploadWatermark(table)
        for row in rows {
            if let v = row[wire] as? Int64 ?? (row[wire] as? Int).map(Int64.init) {
                if v > max { max = v }
            }
        }
        cursors.setUploadWatermark(table, upTo: max)
    }

    // MARK: - Pull

    func upsertPulledRows(table: String, rows: [[String: Any?]]) async throws {
        let mobile = SyncNameMap.mobileTable(table)
        let info = try await tableInfo(mobile)
        guard !info.columns.isEmpty else { return }
        let known = Set(info.columns.map(\.name))

        try await dbWriter.write { db in
            for row in rows {
                var local = SyncNameMap.toLocalRow(row).filter { known.contains($0.key) }
                // BYTEA columns arrive as base64 strings — decode them back
                // to Data for the local BLOB column or the row would store
                // the encoded text (invisible TEXT-in-BLOB corruption).
                for key in local.keys where info.isBlob(key) {
                    if let s = local[key] as? String {
                        local[key] = Data(base64Encoded: s)
                    }
                }
                // A pulled row is by definition synced — flag it locally so the
                // next upload pass doesn't echo it straight back to the server.
                if info.hasSynced { local["synced"] = 1 }
                let keys = local.keys.sorted()
                guard !keys.isEmpty else { continue }
                let cols = keys.map { "\"\($0)\"" }.joined(separator: ", ")
                let marks = keys.map { _ in "?" }.joined(separator: ", ")
                let values: [DatabaseValueConvertible?] = keys.map { Self.convert(local[$0] ?? nil) }
                try db.execute(
                    sql: "INSERT OR REPLACE INTO \"\(mobile)\" (\(cols)) VALUES (\(marks))",
                    arguments: StatementArguments(values)
                )
            }
        }
    }

    // MARK: - Internals

    /// Columns that order rows by time, in preference order. `day`-keyed
    /// mutable tables intentionally absent — they take the full-upload path.
    /// `addedAt` is absent too: the only syncable table carrying it is
    /// `pairedDevice`, a mutable registry whose status/nickname/lastSeenAt
    /// edits must re-upload — a watermark on it would only ever ship new rows.
    private static let watermarkColumns = ["ts", "startTs", "endTs", "takenAt", "capturedAt"]

    private struct TableInfo {
        struct Column { let name: String; let pkRank: Int; let type: String }
        let columns: [Column]
        var hasSynced: Bool { columns.contains { $0.name == "synced" } }
        /// Primary-key columns ordered by their position in the key.
        var pkColumns: [String] {
            columns.filter { $0.pkRank > 0 }.sorted { $0.pkRank < $1.pkRank }.map(\.name)
        }
        /// True when the column's declared affinity is BLOB — pulled BYTEA
        /// payloads arrive base64-encoded and must decode back to Data.
        func isBlob(_ name: String) -> Bool {
            columns.contains { $0.name == name && $0.type.uppercased().contains("BLOB") }
        }
    }

    private func tableInfo(_ mobileTable: String) async throws -> TableInfo {
        let rows = try await dbWriter.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(\"\(mobileTable)\")")
        }
        // A GRDB Row is a collection of (columnName, DatabaseValue) pairs.
        return TableInfo(columns: rows.compactMap { row in
            var name: String?
            var type = ""
            var pkRank = 0
            for (key, value) in row {
                switch key {
                case "name": if case .string(let s) = value.storage { name = s }
                case "type": if case .string(let s) = value.storage { type = s }
                case "pk": if case .int64(let n) = value.storage { pkRank = Int(n) }
                default: break
                }
            }
            return name.map { TableInfo.Column(name: $0, pkRank: pkRank, type: type) }
        })
    }

    private func dictionary(from row: Row) -> [String: Any?] {
        var dict: [String: Any?] = [:]
        for (name, value) in row {
            dict[name] = value.unwrapped
        }
        return dict
    }

    private static func convert(_ value: Any?) -> DatabaseValueConvertible? {
        switch value {
        case nil, is NSNull: return nil
        case let v as Bool: return v ? 1 : 0
        case let v as Int64: return v
        case let v as Int: return Int64(v)
        case let v as Double: return v
        case let v as String: return v
        case let v as Data: return v
        default: return String(describing: value!)
        }
    }
}

private extension DatabaseValue {
    var unwrapped: Any? {
        switch storage {
        case .null: return nil
        case .int64(let v): return v
        case .double(let v): return v
        case .string(let v): return v
        case .blob(let v): return v
        }
    }
}
