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
/// - **Append tables** (anything with an `ts`/`startTs` column, e.g. `hrSample`):
///   watermark upload — only rows newer than the last uploaded timestamp.
/// - **Mutable tables** (`dailyMetric`, `sleepSession`, …): full re-upload
///   each pass. Day-keyed tables are small and rows get *edited* (a watermark
///   would silently miss an edited yesterday), and the server upserts on the
///   natural key anyway.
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

        if let watermarkColumn = info.columns.first(where: { Self.watermarkColumns.contains($0.name) }) {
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
        let raw = try await dbWriter.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \"\(mobile)\" LIMIT ?", arguments: [limit])
        }
        return raw.map { SyncNameMap.toWireRow(dictionary(from: $0)) }
    }

    func markSynced(table: String, rows: [[String: Any?]]) async {
        let mobile = SyncNameMap.mobileTable(table)
        // Only watermark-driven (append) tables have a cursor to advance; the
        // mutable-table full re-upload makes its own progress each pass.
        guard let info = try? await tableInfo(mobile),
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
                let local = SyncNameMap.toLocalRow(row).filter { known.contains($0.key) }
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
    private static let watermarkColumns = ["ts", "startTs", "endTs", "takenAt", "addedAt", "capturedAt"]

    private struct TableInfo {
        struct Column { let name: String }
        let columns: [Column]
    }

    private func tableInfo(_ mobileTable: String) async throws -> TableInfo {
        let rows = try await dbWriter.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(\"\(mobileTable)\")")
        }
        // A GRDB Row is a collection of (columnName, DatabaseValue) pairs.
        return TableInfo(columns: rows.compactMap { row in
            for (name, value) in row where name == "name" {
                if case .string(let column) = value.storage { return TableInfo.Column(name: column) }
            }
            return nil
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
