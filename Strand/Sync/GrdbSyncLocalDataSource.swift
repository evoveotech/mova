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
/// - **Declared-mutable tables** (`SyncStreams.mutable`): full re-upload of
///   the snapshot, even when they carry a ts-shaped column — but only when a
///   real local write committed since the last upload (a watermark would
///   silently miss an edited yesterday, and the server upserts on the
///   natural key anyway). The dirty stamp is written by
///   `MutableTableDirtyObserver`; without it ~26 untouched snapshots would
///   re-ship on every deep pass.
///
/// Rows a table can't accept (NOT NULL column absent from the payload) fail
/// inside the coordinator's per-table catch and surface as sync errors — one
/// bad table never blocks the rest.
final class GrdbSyncLocalDataSource: SyncLocalDataSource {
    private let dbWriter: any DatabaseWriter
    private let cursors: SyncCursorStore
    /// Memoized `PRAGMA table_info` per mobile table — a store's schema is
    /// fixed for the connection's lifetime, and the PRAGMA was being run once
    /// per table per pass (~44 passes' worth of metadata reads that can never
    /// change). Keyed on the post-mapping local name.
    private let infoCache = LockedBox<[String: TableInfo]>([:])
    /// Stamp the last `readDirtyRows` saw per mutable table, so `markSynced`
    /// records exactly which writes an upload covered — a write that lands
    /// BETWEEN read and upload keeps the table dirty for the next pass.
    private var readStamps: [String: Int64] = [:]
    /// Counts in-flight `upsertPulledRows` writes: pulled rows came FROM the
    /// server, so letting them stamp tables dirty would echo every pulled
    /// batch straight back up on the next pass.
    private let pullWrites = PullWriteCounter()
    /// Retained so the registration (the `.observerLifetime` default) lives
    /// exactly as long as this data source — `Repository` caches the shared
    /// instance, so the observer also covers edits that land BETWEEN passes.
    private let dirtyObserver: MutableTableDirtyObserver

    init(dbWriter: any DatabaseWriter, cursors: SyncCursorStore = SyncCursorStore()) {
        self.dbWriter = dbWriter
        self.cursors = cursors
        dirtyObserver = MutableTableDirtyObserver(
            tables: SyncStreams.mutable,
            suppressed: { [pullWrites] in pullWrites.inFlight },
            onDirty: { cursors.noteMutableWrite($0) })
        dbWriter.add(transactionObserver: dirtyObserver)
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

        // Mutable/day-keyed table: re-upload the snapshot (small, edit-safe)
        // — but only when a local write committed since the last upload.
        if SyncStreams.mutable.contains(table) {
            guard cursors.isMutableDirty(table) else { return [] }
            readStamps[table] = cursors.mutableStamp(table)
        }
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
            // primary key). Rows whose pk args are all non-NULL go through a
            // chunked `IN (VALUES …)` update — one statement per ~300 rows
            // instead of one compile+step per uploaded row; a NULL pk arg
            // keeps the old per-row `IS ?` path, which `IN` equality can't
            // express (`IS` is NULL-safe, `=`/`IN` never match NULL).
            let pk = info.pkColumns
            guard !pk.isEmpty else { return }
            try? await dbWriter.write { db in
                var tuples: [[DatabaseValueConvertible?]] = []
                var nullArgRows: [[String: Any?]] = []
                for row in rows {
                    let args: [DatabaseValueConvertible?] = pk.map {
                        Self.convert(row[SyncNameMap.camelToSnake($0)] ?? nil)
                    }
                    if args.contains(where: { $0 == nil }) {
                        nullArgRows.append(row)
                    } else {
                        tuples.append(args)
                    }
                }
                let lhs = "(" + pk.map { "\"\($0)\"" }.joined(separator: ", ") + ")"
                // SQLite's SQLITE_MAX_VARIABLE_NUMBER is 999 on the oldest
                // supported builds; keep the bound-variable count under it.
                let chunkSize = Swift.max(1, 900 / pk.count)
                var index = 0
                while index < tuples.count {
                    let chunk = tuples[index ..< min(index + chunkSize, tuples.count)]
                    let marks = chunk
                        .map { "(" + $0.map { _ in "?" }.joined(separator: ",") + ")" }
                        .joined(separator: ",")
                    try db.execute(
                        sql: "UPDATE \"\(mobile)\" SET synced = 1 WHERE \(lhs) IN (VALUES \(marks))",
                        arguments: StatementArguments(chunk.flatMap { $0 })
                    )
                    index += chunkSize
                }
                if !nullArgRows.isEmpty {
                    let whereClause = pk.map { "\"\($0)\" IS ?" }.joined(separator: " AND ")
                    for row in nullArgRows {
                        let args: [DatabaseValueConvertible?] = pk.map {
                            Self.convert(row[SyncNameMap.camelToSnake($0)] ?? nil)
                        }
                        try db.execute(
                            sql: "UPDATE \"\(mobile)\" SET synced = 1 WHERE \(whereClause)",
                            arguments: StatementArguments(args)
                        )
                    }
                }
            }
            return
        }

        // Mutable: the upload covered writes up to the stamp seen at read
        // time. A write that landed meanwhile carries a LATER stamp, so the
        // table stays dirty and re-uploads next pass.
        if SyncStreams.mutable.contains(table) {
            cursors.noteMutableUploaded(table, stamp: readStamps.removeValue(forKey: table) ?? 0)
            return
        }

        // Watermark-driven append streams are the only other kind with a
        // cursor to advance.
        guard let watermarkColumn = info.columns.first(where: { Self.watermarkColumns.contains($0.name) }) else { return }
        let wire = SyncNameMap.camelToSnake(watermarkColumn.name)
        var max: Int64 = cursors.getUploadWatermark(table)
        for row in rows {
            if let v = row[wire] as? Int64 ?? (row[wire] as? Int).map(Int64.init) {
                if v > max { max = v }
            }
        }
        cursors.setUploadWatermark(table, upTo: max)
    }

    /// Spec 035 — `hasUnsyncedRows` mirrors the upload taxonomy above:
    /// `synced`-flag tables → any unflipped row (LIMIT 1 — the column carries
    /// no index, but this is the same scan the upload drain already runs);
    /// watermark append tables → local max past the upload watermark;
    /// declared-mutable → the dirty stamp. Pulled rows land `synced = 1` /
    /// never stamp dirty, so server data never counts as unsent.
    func hasUnsyncedRows(table: String) async throws -> Bool {
        let mobile = SyncNameMap.mobileTable(table)
        let info = try await tableInfo(mobile)
        guard !info.columns.isEmpty else { return false }
        if info.hasSynced {
            return try await dbWriter.read { db in
                try Row.fetchOne(db, sql: "SELECT 1 FROM \"\(mobile)\" WHERE synced = 0 LIMIT 1") != nil
            }
        }
        if SyncStreams.mutable.contains(table) {
            return cursors.isMutableDirty(table)
        }
        if let watermarkColumn = info.columns.first(where: { Self.watermarkColumns.contains($0.name) }) {
            let maxTs = try await dbWriter.read { db in
                try Int64.fetchOne(db, sql: "SELECT MAX(\"\(watermarkColumn.name)\") FROM \"\(mobile)\"")
            }
            return (maxTs ?? 0) > cursors.getUploadWatermark(table)
        }
        return false
    }

    // MARK: - Pull

    func upsertPulledRows(table: String, rows: [[String: Any?]]) async throws {
        let mobile = SyncNameMap.mobileTable(table)
        let info = try await tableInfo(mobile)
        guard !info.columns.isEmpty else { return }
        let known = Set(info.columns.map(\.name))

        // Pulled rows must not stamp mutable tables dirty (they came FROM the
        // server — re-uploading them is pure echo). A local write committed
        // inside this window by another transaction is the rare miss; it
        // self-heals on the next write to that table.
        pullWrites.begin()
        defer { pullWrites.end() }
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
                // cachedStatement reuses the compiled INSERT for every row
                // with the same column set — pulled batches share one shape,
                // so this replaces one sqlite3_prepare per row with one per
                // distinct signature.
                let stmt = try db.cachedStatement(
                    sql: "INSERT OR REPLACE INTO \"\(mobile)\" (\(cols)) VALUES (\(marks))")
                try stmt.execute(arguments: StatementArguments(values))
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
        if let cached = infoCache.with({ $0[mobileTable] }) { return cached }
        let rows = try await dbWriter.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(\"\(mobileTable)\")")
        }
        // A GRDB Row is a collection of (columnName, DatabaseValue) pairs.
        let info = TableInfo(columns: rows.compactMap { row in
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
        infoCache.with { $0[mobileTable] = info }
        return info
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

/// Lock-protected box for the memoized `tableInfo` map — the data source's
/// methods are `async` and the coordinator calls them from multiple tasks.
private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// Counts `upsertPulledRows` writes in flight so `MutableTableDirtyObserver`
/// can tell pulled rows (server → device) from real local edits — pulled
/// rows must not stamp tables dirty or they'd echo straight back up.
private final class PullWriteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var inFlight: Bool { lock.lock(); defer { lock.unlock() }; return count > 0 }
    func begin() { lock.lock(); count += 1; lock.unlock() }
    func end() { lock.lock(); count -= 1; lock.unlock() }
}

/// Stamps each `SyncStreams.mutable` table dirty in the cursor store when a
/// real local write commits — that's what lets a pass skip re-uploading an
/// untouched mutable snapshot. Registered on the data source's `dbWriter`
/// for its lifetime; pull writes are filtered via `suppressed`.
private final class MutableTableDirtyObserver: TransactionObserver {
    /// Local (camelCase) table name → wire (snake_case) name.
    private let watched: [String: String]
    private let suppressed: () -> Bool
    private let onDirty: (String) -> Void
    private var pending = Set<String>()

    init(tables: [String], suppressed: @escaping () -> Bool, onDirty: @escaping (String) -> Void) {
        watched = Dictionary(uniqueKeysWithValues: tables.map { (SyncNameMap.mobileTable($0), $0) })
        self.suppressed = suppressed
        self.onDirty = onDirty
    }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool { true }

    func databaseDidChange() {}

    func databaseDidChange(with event: DatabaseEvent) {
        if watched[event.tableName] != nil { pending.insert(event.tableName) }
    }

    func databaseDidCommit(_ db: Database) {
        defer { pending.removeAll() }
        guard !suppressed() else { return }
        for mobile in pending {
            if let table = watched[mobile] { onDirty(table) }
        }
    }

    func databaseDidRollback(_ db: Database) { pending.removeAll() }
}
