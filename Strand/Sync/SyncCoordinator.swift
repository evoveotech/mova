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
    /// Deep budgets are a backstop, not a slice: 400 pages × 5,000 rows drains
    /// ~2M rows in one pass (a full account restore), instead of needing the
    /// ~50 passes the old 30-page cap implied.
    static let deepUploadsPerPass = 160
    static let deepPullsPerPass = 400
    static let lightBudgetPerPass = SyncStreams.all.count
    /// Parallel pull lanes for a deep pass. Pages of one table are sequential
    /// (the `since`→`upTo` cursor is ordered), so concurrency is across tables
    /// only — four lanes spread the giant sensor tables without racing cursors.
    static let pullLanes = 4
    /// Hot-window cap per table: ~8 × 5,000 newest rows land before the
    /// backlog drain so the rings (today/yesterday) light up within the
    /// first minute of a restore.
    static let hotPagesPerTable = 8

    let http: SyncHttpClient
    let cursors: SyncCursorStore
    let local: SyncLocalDataSource
    /// Rows-pulled callback on the main actor — the store turns it into a
    /// "Restoring your data — N" indicator during deep passes.
    let onPullProgress: (@MainActor (Int) -> Void)?
    /// Fires once after the hot-window phase — the store posts
    /// `movaHostedSyncApplied` so Today rebuilds with the recent rows while
    /// the backlog is still draining.
    let onHotPhaseDone: (@MainActor () -> Void)?
    /// spec 036 FR-18: a `status()` response the caller already fetched this pass — the store's
    /// deep-pass restore meter makes the identical call one line above the coordinator, so a deep
    /// pass paid the request twice. nil means "fetch it yourself" (light passes, failed probe).
    private let knownStatus: SyncStatusResponse?

    init(http: SyncHttpClient, cursors: SyncCursorStore, local: SyncLocalDataSource,
         onPullProgress: (@MainActor (Int) -> Void)? = nil,
         onHotPhaseDone: (@MainActor () -> Void)? = nil,
         knownStatus: SyncStatusResponse? = nil) {
        self.http = http
        self.cursors = cursors
        self.local = local
        self.onPullProgress = onPullProgress
        self.onHotPhaseDone = onHotPhaseDone
        self.knownStatus = knownStatus
    }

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

        // Pull pacing tiers with the pass: deep drains at ~110 pulls/min
        // (server bucket is 120), light passes keep the gentle ~29/min.
        await http.setFastPulls(deep)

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
        // Order is restore-priority, not the wire list: the small user-visible
        // tables (daily_metric, sleep_session, journal…) land first so the UI
        // lights up within seconds, then the high-frequency sensor bulk
        // backfills. Light passes stay a sequential round-robin; deep passes
        // drain across a worker pool — the cursor persists, so a pass that
        // hits the budget cap resumes cleanly on the next pass.
        let pullOrder = SyncStreams.mutable + SyncStreams.append
        if deep {
            // Hot window first: each table's NEWEST pages land (today's and
            // yesterday's rows — what the rings score from), then the
            // ascending drain backfills the gap and skips the hot region.
            let hot = await hotPull(order: pullOrder, into: &pulled, errors: &errors)
            if !pulled.isEmpty { await onHotPhaseDone?() }
            await deepPull(order: pullOrder, hot: hot, into: &pulled, errors: &errors)
        } else {
            // Server-side change probe before pulling: `status()` is ONE
            // request and reports each table's last write time, so a pass with
            // nothing new costs that call alone — the un-gated version issued
            // a paced pull (~2 s of radio spacing each) for all ~43 tables
            // every 30 minutes. A status failure degrades to pulling every
            // table — the pre-gate behavior — rather than skipping coverage.
            let tops: [String: Int64]?
            if let knownStatus {
                tops = Dictionary(uniqueKeysWithValues: knownStatus.tables.map { ($0.table, $0.lastUpdatedAt) })
            } else {
                tops = (try? await http.status()).map { status in
                    Dictionary(uniqueKeysWithValues: status.tables.map { ($0.table, $0.lastUpdatedAt) })
                }
            }
            var pullBudget = Self.lightBudgetPerPass
            for table in Self.lightPullTargets(order: pullOrder, tops: tops,
                                               highwaterOf: cursors.getHighwater) where pullBudget > 0 {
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
        }

        return SyncSummary(uploaded: uploaded, pulled: pulled, errors: errors)
    }

    /// The light pass's pull set: when `status()` answered (`tops` non-nil),
    /// only tables whose server `lastUpdatedAt` is newer than the pulled
    /// highwater have anything to fetch — the same comparison `hotPull`
    /// applies (`top > cursor`). `tops == nil` means the probe failed, and
    /// the pass pulls everything it would have before the gate existed.
    /// Extracted so the gating decision is unit-testable without HTTP.
    static func lightPullTargets(order: [String], tops: [String: Int64]?,
                                 highwaterOf: (String) -> Int64) -> [String] {
        guard let tops else { return order }
        return order.filter { (tops[$0] ?? 0) > highwaterOf($0) }
    }

    /// Restore "hot window": pulls every backloged table NEWEST-FIRST
    /// (`order=desc`, bounded pages) so the freshest rows — the ones the
    /// rings score — land within seconds instead of after the full crawl.
    /// Returns per-table (floor, top) for tables the hot pass only partially
    /// covered: the ascending drain then runs cursor→floor and jumps to
    /// `top`. Tables the hot pass covered entirely have their cursor pushed
    /// to `top` here so the drain skips them outright. Nothing is skipped
    /// permanently — coverage stays contiguous because `before` paging is
    /// inclusive at the boundary second.
    private func hotPull(order: [String],
                         into pulled: inout [String: Int],
                         errors: inout [String]) async -> [String: (floor: Int64, top: Int64)] {
        var resolvedStatus = knownStatus
        if resolvedStatus == nil { resolvedStatus = try? await http.status() }
        guard let status = resolvedStatus else { return [:] }
        let tops = Dictionary(uniqueKeysWithValues: status.tables.map { ($0.table, $0.lastUpdatedAt) })
        let lanes: [[String]] = (0..<Self.pullLanes).map { lane in
            order.enumerated().compactMap { $0.offset % Self.pullLanes == lane ? $0.element : nil }
        }
        let results = await withTaskGroup(
            of: [(table: String, pulled: Int, floor: Int64, top: Int64, complete: Bool, error: String?)].self
        ) { group -> [(String, Int, Int64, Int64, Bool, String?)] in
            for lane in lanes {
                group.addTask {
                    var out: [(String, Int, Int64, Int64, Bool, String?)] = []
                    for table in lane {
                        guard let top = tops[table] else { continue }
                        let cursor = self.cursors.getHighwater(table)
                        guard top > cursor else { continue }   // already caught up
                        var before = Int64.max
                        var floor = Int64.max
                        var total = 0
                        var complete = false
                        var failure: String? = nil
                        for _ in 0..<Self.hotPagesPerTable {
                            do {
                                let resp = try await self.http.pullDesc(
                                    table: table, before: before, limit: SyncProtocol.maxPageSize)
                                if !resp.rows.isEmpty {
                                    let decoded = resp.rows.map { $0.mapValues { $0.value } }
                                    try await self.local.upsertPulledRows(table: table, rows: decoded)
                                    total += resp.rows.count
                                    if let onPullProgress = self.onPullProgress {
                                        await onPullProgress(resp.rows.count)
                                    }
                                }
                                floor = min(floor, resp.upTo)
                                if !resp.hasMore || resp.upTo <= cursor {
                                    complete = true  // reached the bottom / the synced region
                                    break
                                }
                                if resp.upTo >= before { break }  // same-second wall — drain covers the rest
                                before = resp.upTo
                            } catch is CancellationError {
                                break
                            } catch {
                                failure = "hot-pull:\(table):\(Self.diagnostic(error))"
                                NSLog("[MOVA Sync] %@", failure!)
                                break
                            }
                        }
                        out.append((table, total, floor, top, complete, failure))
                    }
                    return out
                }
            }
            var all: [(String, Int, Int64, Int64, Bool, String?)] = []
            for await laneResults in group { all.append(contentsOf: laneResults) }
            return all
        }
        var bounds: [String: (floor: Int64, top: Int64)] = [:]
        for (table, count, floor, top, complete, failure) in results {
            if count > 0 { pulled[table] = count }
            if let failure { errors.append(failure) }
            if complete {
                cursors.setHighwater(table, upTo: top)
            } else if floor < Int64.max {
                bounds[table] = (floor, top)
            }
        }
        return bounds
    }

    /// Deep-pass pull: `pullLanes` workers, each draining a round-robin slice
    /// of `order` at `maxPageSize`, drawing pages from a shared budget so a
    /// lane that finishes early frees room for the giant tables. Per-table
    /// results are merged after the group so `pulled`/`errors` stay on the
    /// caller's task. `hot` carries the hot-window bounds: a lane that
    /// ascends to `floor` jumps its cursor to `top` instead of re-pulling
    /// the region the hot pass already applied.
    private func deepPull(order: [String],
                          hot: [String: (floor: Int64, top: Int64)] = [:],
                          into pulled: inout [String: Int],
                          errors: inout [String]) async {
        let permits = PullPermits(Self.deepPullsPerPass)
        let lanes: [[String]] = (0..<Self.pullLanes).map { lane in
            order.enumerated().compactMap { $0.offset % Self.pullLanes == lane ? $0.element : nil }
        }
        let results = await withTaskGroup(
            of: [(table: String, pulled: Int, error: String?)].self
        ) { group -> [(String, Int, String?)] in
            for lane in lanes {
                group.addTask {
                    var out: [(String, Int, String?)] = []
                    var stopped = false
                    for table in lane {
                        if stopped { break }
                        var since = self.cursors.getHighwater(table)
                        var hasMore = true
                        var total = 0
                        var failure: String? = nil
                        while hasMore {
                            guard await permits.take() else { stopped = true; break }
                            do {
                                let resp = try await self.http.pull(
                                    table: table, since: since, limit: SyncProtocol.maxPageSize)
                                if !resp.rows.isEmpty {
                                    let decoded = resp.rows.map { $0.mapValues { $0.value } }
                                    try await self.local.upsertPulledRows(table: table, rows: decoded)
                                    total += resp.rows.count
                                    if let onPullProgress = self.onPullProgress {
                                        await onPullProgress(resp.rows.count)
                                    }
                                }
                                since = resp.upTo
                                hasMore = resp.hasMore
                                if let h = hot[table], since >= h.floor {
                                    since = h.top   // hot pass owns [floor, top]
                                    hasMore = false
                                }
                            } catch is CancellationError {
                                stopped = true // pass cancelled — cursor persists below
                                break
                            } catch {
                                failure = "pull:\(table):\(Self.diagnostic(error))"
                                NSLog("[MOVA Sync] %@", failure!)
                                break
                            }
                        }
                        self.cursors.setHighwater(table, upTo: since)
                        out.append((table, total, failure))
                    }
                    return out
                }
            }
            var all: [(String, Int, String?)] = []
            for await laneResults in group { all.append(contentsOf: laneResults) }
            return all
        }
        for (table, count, failure) in results {
            if count > 0 { pulled[table] = count }
            if let failure { errors.append(failure) }
        }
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

/// Shared page budget for a parallel pull drain — lanes take permits until
/// the pass cap so the pool, not any one lane, is what the budget limits.
private actor PullPermits {
    private var left: Int
    init(_ count: Int) { left = count }
    func take() -> Bool {
        guard left > 0 else { return false }
        left -= 1
        return true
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
