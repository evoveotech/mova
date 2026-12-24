import Foundation

/// Orchestrates two-way hosted sync: uploads local changes and pulls server
/// changes for each syncable table. Runs in an independent background task and
/// must never delay or interfere with the BLE strap sync path. The local GRDB
/// store remains authoritative; the server is a secondary copy.
///
/// The coordinator is table-agnostic: it delegates row reading/writing to a
/// `SyncLocalDataSource` that the app's existing data layer implements. This
/// keeps the sync client decoupled from the GRDB schema and avoids duplicating
/// DAO logic.
///
/// SCAFFOLDED — not compiled in this environment (no Swift toolchain on
/// Windows). Must be compiled on macOS with Xcode to verify.
struct SyncCoordinator {
    let http: SyncHttpClient
    let cursors: SyncCursorStore
    let local: SyncLocalDataSource

    /// Runs one full sync pass: upload local changes for all syncable tables,
    /// then pull server changes. Returns a summary. Failures on individual
    /// tables are logged and skipped — one table's failure must not block the
    /// others.
    func syncOnce() async -> SyncSummary {
        var uploaded: [String: Int] = [:]
        var pulled: [String: Int] = [:]
        var errors: [String] = []

        // == Upload phase: push local changes to the server ==
        for table in SyncStreams.all {
            do {
                let rows = try await local.readDirtyRows(table: table, limit: SyncProtocol.maxBatchSize)
                guard !rows.isEmpty else { continue }
                var totalInserted = 0
                for batch in rows.chunked(SyncProtocol.maxBatchSize) {
                    let request = SyncUploadRequest(table: table, rows: batch.map { $0.mapValues(AnyCodable.init) })
                    let resp = try await http.upload(request)
                    totalInserted += resp.inserted
                }
                uploaded[table] = totalInserted
                await local.markSynced(table: table, rows: rows)
            } catch {
                let entry = "upload:\(table):\(Self.diagnostic(error))"
                NSLog("[MOVA Sync] %@", entry)
                errors.append(entry)
            }
        }

        // == Pull phase: pull server changes since the last highwater ==
        for table in SyncStreams.all {
            do {
                var since = cursors.getHighwater(table)
                var hasMore = true
                var totalPulled = 0
                while hasMore {
                    let resp = try await http.pull(table: table, since: since, limit: SyncProtocol.defaultPageSize)
                    if !resp.rows.isEmpty {
                        let decoded = resp.rows.map { $0.mapValues { $0.value } }
                        try await local.upsertPulledRows(table: table, rows: decoded)
                        totalPulled += resp.rows.count
                    }
                    since = resp.upTo
                    hasMore = resp.hasMore
                }
                if totalPulled > 0 { pulled[table] = totalPulled }
                cursors.setHighwater(table, upTo: since)
            } catch {
                let entry = "pull:\(table):\(Self.diagnostic(error))"
                NSLog("[MOVA Sync] %@", entry)
                errors.append(entry)
            }
        }

        return SyncSummary(uploaded: uploaded, pulled: pulled, errors: errors)
    }

    // Server messages and database descriptions may contain row values. Expose codes only.
    static func diagnostic(_ error: Error) -> String {
        if let sync = error as? SyncError {
            switch sync {
            case let .httpError(status, _): return "HTTP \(status)"
            case .authFailed, .noRefreshToken: return "Session rejected"
            case .invalidResponse: return "Invalid response"
            }
        }
        if error is DecodingError { return "Response decoding failed" }
        let ns = error as NSError
        return "\(ns.domain) (\(ns.code))"
    }
}

struct SyncSummary {
    let uploaded: [String: Int]
    let pulled: [String: Int]
    let errors: [String]
    var success: Bool { errors.isEmpty }
}

/// Abstraction over the local data layer (GRDB). The app's existing data layer
/// implements this so the sync client stays decoupled from the GRDB schema.
/// All calls may throw — the coordinator catches per-table so one failing
/// table surfaces in `SyncSummary.errors` without blocking the others.
protocol SyncLocalDataSource: AnyObject {
    /// Reads rows that need uploading (dirty, not yet synced) for the table.
    func readDirtyRows(table: String, limit: Int) async throws -> [[String: Any?]]

    /// Marks the given rows as synced (so they are not re-uploaded).
    func markSynced(table: String, rows: [[String: Any?]]) async

    /// Upserts server-pulled rows into the local store (local stays authoritative).
    func upsertPulledRows(table: String, rows: [[String: Any?]]) async throws
}

extension Array {
    /// Splits this array into chunks of the given size.
    func chunked(_ size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
