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
    /// Per-pass request ceilings, tiered by power state — the enterprise
    /// "back up while charging" pattern. A `deep` pass (external power) drains
    /// the historical backlog; a light pass (battery) ships only the newest
    /// batch/page per table — one round-robin lap — so a sync on battery is a
    /// handful of spaced requests, not a sustained radio session.
    static let deepUploadsPerPass = 40
    static let deepPullsPerPass = 30
    static let lightBudgetPerPass = SyncStreams.all.count

    let http: SyncHttpClient
    let cursors: SyncCursorStore
    let local: SyncLocalDataSource

    /// Runs one sync pass: upload local changes for all syncable tables,
    /// then pull server changes. `deep` tiers the request budget — callers on
    /// battery pass `false` (newest tail only); external power or an explicit
    /// user tap pass `true` and drain the backlog. Failures on individual
    /// tables are logged and skipped — one table's failure must not block the
    /// others.
    func syncOnce(deep: Bool) async -> SyncSummary {
        var uploaded: [String: Int] = [:]
        var pulled: [String: Int] = [:]
        var errors: [String] = []

        // == Upload phase: push local changes to the server ==
        // Round-robin one batch per table first — `readDirtyRows` returns the
        // newest dirty rows, so pass one lands the recent tail of EVERY table.
        // Remaining budget then drains the biggest backlogs; the 30-minute
        // pass cadence is the slow background backfill for old history.
        // Mutable tables re-upload their full (capped) snapshot each read, so
        // they get one batch per pass — looping them would just resend the
        // same slice and burn budget.
        var uploadBudget = deep ? Self.deepUploadsPerPass : Self.lightBudgetPerPass
        var pending = Set(SyncStreams.all)
        while uploadBudget > 0 && !pending.isEmpty {
            var progressed = false
            for table in SyncStreams.all where pending.contains(table) && uploadBudget > 0 {
                do {
                    let rows = try await local.readDirtyRows(table: table, limit: SyncProtocol.maxBatchSize)
                    if rows.isEmpty || SyncStreams.mutable.contains(table) {
                        pending.remove(table)
                    }
                    guard !rows.isEmpty else { continue }
                    uploaded[table, default: 0] += try await uploadInChunks(table: table, rows: rows)
                    uploadBudget -= 1
                    await local.markSynced(table: table, rows: rows)
                    progressed = true
                    if rows.count < SyncProtocol.maxBatchSize {
                        pending.remove(table) // short read — table drained
                    }
                } catch is CancellationError {
                    uploadBudget = 0 // pass cancelled — stop quietly, stay dirty
                    break
                } catch {
                    let entry = "upload:\(table):\(Self.diagnostic(error))"
                    NSLog("[MOVA Sync] %@", entry)
                    errors.append(entry)
                    pending.remove(table) // don't retry a failing table this pass
                }
            }
            if !progressed { break }
        }

        // == Pull phase: pull server changes since the last highwater ==
        // Bounded like the upload phase — the cursor persists, so a large
        // server-side backlog drains across passes instead of one pass
        // hammering the pull bucket (and the app's radio) for minutes.
        var pullBudget = deep ? Self.deepPullsPerPass : Self.lightBudgetPerPass
        for table in SyncStreams.all where pullBudget > 0 {
            do {
                var since = cursors.getHighwater(table)
                var hasMore = true
                var totalPulled = 0
                while hasMore && pullBudget > 0 {
                    let resp = try await http.pull(table: table, since: since, limit: SyncProtocol.defaultPageSize)
                    pullBudget -= 1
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
            } catch is CancellationError {
                pullBudget = 0 // pass cancelled — stop quietly, cursor persists
                break
            } catch {
                let entry = "pull:\(table):\(Self.diagnostic(error))"
                NSLog("[MOVA Sync] %@", entry)
                errors.append(entry)
            }
        }

        return SyncSummary(uploaded: uploaded, pulled: pulled, errors: errors)
    }

    /// Uploads one batch, halving recursively when the server rejects the body
    /// as too large (HTTP 413 — `SYNC_MAX_UPLOAD_BYTES`, 4MB). Chunking by row
    /// count alone lets a wide table (waveform/raw-sample rows) build a body
    /// over the cap — without splitting that table 413s on EVERY pass and its
    /// rows never reach the server. A 413 from the per-user row quota
    /// (`QUOTA_EXCEEDED`) is a policy rejection, not a size problem — splitting
    /// can't help it, so it propagates.
    private func uploadInChunks(table: String, rows: [[String: Any?]]) async throws -> Int {
        do {
            let request = SyncUploadRequest(table: table, rows: rows.map { $0.mapValues(AnyCodable.init) })
            return try await http.upload(request).inserted
        } catch let SyncError.httpError(413, message) where rows.count > 1
                && !(message?.localizedCaseInsensitiveContains("quota") ?? false) {
            let mid = rows.count / 2
            return try await uploadInChunks(table: table, rows: Array(rows[..<mid]))
                 + uploadInChunks(table: table, rows: Array(rows[mid...]))
        }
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
