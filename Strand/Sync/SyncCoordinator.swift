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
    /// Spec 010 — which channel this pass syncs on. `.auto` (the default)
    /// resolves per pass: `GET /e2e/bundle` + the device's stored DEK decide
    /// between plaintext, ciphertext-with-key, and locked. Pass an explicit
    /// mode when the caller already knows it.
    let e2e: E2eMode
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

    /// Spec 037 — the server's reported total row count for the drain meter,
    /// or nil when the caller didn't fetch `status()` (worker passes). Only
    /// meaningful for deep passes; feeds `RestoreProgressStore.begin`.
    let expectedRows: Int?

    init(http: SyncHttpClient, cursors: SyncCursorStore, local: SyncLocalDataSource,
         expectedRows: Int? = nil,
         e2e: E2eMode = .auto,
         onPullProgress: (@MainActor (Int) -> Void)? = nil,
         onHotPhaseDone: (@MainActor () -> Void)? = nil,
         knownStatus: SyncStatusResponse? = nil) {
        self.http = http
        self.cursors = cursors
        self.local = local
        self.expectedRows = expectedRows
        self.e2e = e2e
        self.onPullProgress = onPullProgress
        self.onHotPhaseDone = onHotPhaseDone
        self.knownStatus = knownStatus
    }

    /// Spec 010 — the account's encryption tier for this pass.
    enum E2eMode {
        case auto               // resolve from the bundle + stored DEK
        case plaintext          // at-rest tier
        case locked             // account is E2E, this device has no DEK
        case unlocked(dek: Data)
    }

    /// Sentinel error entry the store maps to its `e2eLocked` surface — a
    /// locked account produces zero sync traffic, not a plaintext fallback
    /// (FR-06 / NFR-04).
    static let e2eLockedSentinel = "e2e:locked"

    /// Resolves `.auto`: bundle present → unlocked when the device holds the
    /// DEK, locked otherwise; no bundle → plaintext. One GET per pass, only
    /// when needed.
    private func resolveE2e() async throws -> E2eMode {
        guard case .auto = e2e else { return e2e }
        guard try await http.e2eBundle() != nil else { return .plaintext }
        if let dek = SyncAuthManager().e2eDek {
            return .unlocked(dek: dek)
        }
        return .locked
    }

    /// A pull channel: the plaintext mirrors OR the ciphertext table, sharing
    /// cursor/upsert semantics. E2E accounts sync BOTH — the ciphertext channel
    /// carries post-opt-in rows; the plaintext channel still holds pre-opt-in
    /// history a new device must restore (FR-05).
    private struct PullChannel {
        /// Prefix on the cursor key — "" for plaintext, "e2e:" for ciphertext
        /// so the two channels track independent highwaters per table.
        let cursorPrefix: String
        let pull: (String, Int64, Int) async throws -> (upTo: Int64, hasMore: Bool, rows: [[String: Any?]], decodeErrors: Int)
        let pullDesc: (String, Int64, Int) async throws -> (upTo: Int64, hasMore: Bool, rows: [[String: Any?]], decodeErrors: Int)
        /// Table -> newest server_updated_at, for the hot-window bounds.
        let tops: () async throws -> [String: Int64]
    }

    private func plaintextChannel() -> PullChannel {
        PullChannel(
            cursorPrefix: "",
            pull: { table, since, limit in
                let r = try await self.http.pull(table: table, since: since, limit: limit)
                return (r.upTo, r.hasMore, r.rows.map { $0.mapValues { $0.value } }, 0)
            },
            pullDesc: { table, before, limit in
                let r = try await self.http.pullDesc(table: table, before: before, limit: limit)
                return (r.upTo, r.hasMore, r.rows.map { $0.mapValues { $0.value } }, 0)
            },
            tops: {
                // spec 036 FR-18: reuse the status() the store fetched for the
                // restore meter when it was handed down — one call per pass.
                let s: SyncStatusResponse
                if let known = self.knownStatus { s = known }
                else { s = try await self.http.status() }
                return Dictionary(uniqueKeysWithValues: s.tables.map { ($0.table, $0.lastUpdatedAt) })
            })
    }

    private func e2eChannel(dek: Data) -> PullChannel {
        PullChannel(
            cursorPrefix: "e2e:",
            pull: { table, since, limit in
                let r = try await self.http.pullE2e(table: table, since: since, limit: limit)
                let d = Self.decodeE2eRows(table: table, rows: r.rows, dek: dek)
                return (r.upTo, r.hasMore, d.rows, d.decodeErrors)
            },
            pullDesc: { table, before, limit in
                let r = try await self.http.pullDescE2e(table: table, before: before, limit: limit)
                let d = Self.decodeE2eRows(table: table, rows: r.rows, dek: dek)
                return (r.upTo, r.hasMore, d.rows, d.decodeErrors)
            },
            tops: {
                let s = try await self.http.e2eStatus()
                return Dictionary(uniqueKeysWithValues: s.tables.map { ($0.table, $0.lastUpdatedAt) })
            })
    }

    private static func decodeE2eRows(table: String, rows: [E2eRow], dek: Data)
        -> (rows: [[String: Any?]], decodeErrors: Int)
    {
        var decoded: [[String: Any?]] = []
        var failures = 0
        decoded.reserveCapacity(rows.count)
        for row in rows {
            if let blob = Data(base64Encoded: row.d),
               let plain = SyncCrypto.decryptRow(table: table, blob: blob, dek: dek) {
                decoded.append(plain)
            } else {
                failures += 1   // tampered/foreign-ciphertext — dropped, never applied
            }
        }
        return (decoded, failures)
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

        // Spec 010 — resolve the channel BEFORE any traffic: a locked E2E
        // account must produce zero plaintext sync (FR-06/NFR-04).
        let mode: E2eMode
        do {
            mode = try await resolveE2e()
        } catch {
            return SyncSummary(uploaded: [:], pulled: [:], errors: ["e2e:tier-unconfirmed"])
        }
        if case .locked = mode {
            return SyncSummary(uploaded: [:], pulled: [:], errors: [Self.e2eLockedSentinel])
        }
        var dek: Data? = nil
        if case .unlocked(let d) = mode { dek = d }
        let channels: [PullChannel] = dek == nil
            ? [plaintextChannel()]
            : [e2eChannel(dek: dek!), plaintextChannel()]

        // Pull pacing tiers with the pass: deep drains at ~110 pulls/min
        // (server bucket is 120), light passes keep the gentle ~29/min.
        await http.setFastPulls(deep)

        // Spec 037 — every deep pass publishes the shared drain snapshot so a
        // restore surface can observe a pass it didn't start (scheduler-driven
        // drains included). Light passes never touch it.
        if deep { RestoreProgressStore.shared.begin(expected: expectedRows ?? 0) }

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
                    uploaded[table, default: 0] += try await uploadInChunks(table: table, rows: rows, dek: dek)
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
            // E2E accounts run both channels per table — ciphertext first.
            for channel in channels {
                let hot = await hotPull(order: pullOrder, channel: channel,
                                        into: &pulled, errors: &errors)
                await deepPull(order: pullOrder, channel: channel, hot: hot,
                               into: &pulled, errors: &errors)
            }
            if !pulled.isEmpty { await onHotPhaseDone?() }
        } else {
            // Server-side change probe before pulling: `status()` is ONE
            // request and reports each table's last write time, so a pass with
            // nothing new costs that call alone — the un-gated version issued
            // a paced pull (~2 s of radio spacing each) for all ~43 tables
            // every 30 minutes. A status failure degrades to pulling every
            // table — the pre-gate behavior — rather than skipping coverage.
            // spec 036 FR-18: per channel, so an E2E account probes e2eStatus()
            // for its ciphertext tables and status() for plaintext — and the
            // plaintext probe reuses `knownStatus` when the store handed it down.
            var pullBudget = Self.lightBudgetPerPass
            for channel in channels {
                let tops = try? await channel.tops()
                for table in Self.lightPullTargets(
                        order: pullOrder, tops: tops,
                        highwaterOf: { cursors.getHighwater(channel.cursorPrefix + $0) })
                        where pullBudget > 0 {
                    do {
                        var since = cursors.getHighwater(channel.cursorPrefix + table)
                        var hasMore = true
                        var totalPulled = 0
                        while hasMore && pullBudget > 0 {
                            let page = try await channel.pull(table, since, SyncProtocol.defaultPageSize)
                            pullBudget -= 1
                            if page.decodeErrors > 0 {
                                errors.append("e2e-decode:\(table):\(page.decodeErrors)")
                            }
                            if !page.rows.isEmpty {
                                try await local.upsertPulledRows(table: table, rows: page.rows)
                                totalPulled += page.rows.count
                            }
                            since = page.upTo
                            hasMore = page.hasMore
                        }
                        if totalPulled > 0 { pulled[table, default: 0] += totalPulled }
                        cursors.setHighwater(channel.cursorPrefix + table, upTo: since)
                    } catch is CancellationError {
                        pullBudget = 0 // pass cancelled — stop quietly, cursor persists
                        break
                    } catch {
                        let entry = "pull:\(channel.cursorPrefix)\(table):\(Self.diagnostic(error))"
                        NSLog("[MOVA Sync] %@", entry)
                        errors.append(entry)
                    }
                }
            }
        }

        if deep {
            RestoreProgressStore.shared.finish(
                pulled: pulled.values.reduce(0, +),
                errorCount: errors.count,
                firstError: errors.first)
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
                         channel: PullChannel,
                         into pulled: inout [String: Int],
                         errors: inout [String]) async -> [String: (floor: Int64, top: Int64)] {
        guard let tops = try? await channel.tops() else { return [:] }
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
                        let cursor = self.cursors.getHighwater(channel.cursorPrefix + table)
                        guard top > cursor else { continue }   // already caught up
                        var before = Int64.max
                        var floor = Int64.max
                        var total = 0
                        var complete = false
                        var failure: String? = nil
                        var decodeFailures = 0
                        for _ in 0..<Self.hotPagesPerTable {
                            do {
                                let page = try await channel.pullDesc(table, before, SyncProtocol.maxPageSize)
                                decodeFailures += page.decodeErrors
                                if !page.rows.isEmpty {
                                    try await self.local.upsertPulledRows(table: table, rows: page.rows)
                                    total += page.rows.count
                                    RestoreProgressStore.shared.advance(page.rows.count)
                                    if let onPullProgress = self.onPullProgress {
                                        await onPullProgress(page.rows.count)
                                    }
                                }
                                floor = min(floor, page.upTo)
                                if !page.hasMore || page.upTo <= cursor {
                                    complete = true  // reached the bottom / the synced region
                                    break
                                }
                                if page.upTo >= before { break }  // same-second wall — drain covers the rest
                                before = page.upTo
                            } catch is CancellationError {
                                break
                            } catch {
                                failure = "hot-pull:\(channel.cursorPrefix)\(table):\(Self.diagnostic(error))"
                                NSLog("[MOVA Sync] %@", failure!)
                                break
                            }
                        }
                        if decodeFailures > 0, failure == nil {
                            failure = "e2e-decode:\(table):\(decodeFailures)"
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
            if count > 0 { pulled[table, default: 0] += count }
            if let failure { errors.append(failure) }
            if complete {
                cursors.setHighwater(channel.cursorPrefix + table, upTo: top)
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
                          channel: PullChannel,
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
                        var since = self.cursors.getHighwater(channel.cursorPrefix + table)
                        var hasMore = true
                        var total = 0
                        var failure: String? = nil
                        var decodeFailures = 0
                        while hasMore {
                            guard await permits.take() else { stopped = true; break }
                            do {
                                let page = try await channel.pull(table, since, SyncProtocol.maxPageSize)
                                decodeFailures += page.decodeErrors
                                if !page.rows.isEmpty {
                                    try await self.local.upsertPulledRows(table: table, rows: page.rows)
                                    total += page.rows.count
                                    RestoreProgressStore.shared.advance(page.rows.count)
                                    if let onPullProgress = self.onPullProgress {
                                        await onPullProgress(page.rows.count)
                                    }
                                }
                                since = page.upTo
                                hasMore = page.hasMore
                                if let h = hot[table], since >= h.floor {
                                    since = h.top   // hot pass owns [floor, top]
                                    hasMore = false
                                }
                            } catch is CancellationError {
                                stopped = true // pass cancelled — cursor persists below
                                break
                            } catch {
                                failure = "pull:\(channel.cursorPrefix)\(table):\(Self.diagnostic(error))"
                                NSLog("[MOVA Sync] %@", failure!)
                                break
                            }
                        }
                        if decodeFailures > 0, failure == nil {
                            failure = "e2e-decode:\(table):\(decodeFailures)"
                        }
                        self.cursors.setHighwater(channel.cursorPrefix + table, upTo: since)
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
            if count > 0 { pulled[table, default: 0] += count }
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
    private func uploadInChunks(table: String, rows: [[String: Any?]], dek: Data?) async throws -> Int {
        do {
            if let dek {
                // Spec 010 — blind key + ciphertext per row; the server dedups
                // on the blind key exactly as it did on natural-key columns.
                let keyCols = SyncTableKeys.naturalKeys[table] ?? []
                var envelopes: [E2eRow] = []
                envelopes.reserveCapacity(rows.count)
                for row in rows {
                    guard let nat = SyncCrypto.canonicalNaturalKey(columns: keyCols, row: row) else {
                        throw SyncError.invalidResponse   // missing natural key — can't dedup
                    }
                    let blind = SyncCrypto.blindKey(table: table, canonicalKey: nat, dek: dek)
                    let ct = try SyncCrypto.encryptRow(table: table, row: row, dek: dek)
                    envelopes.append(E2eRow(
                        k: blind.base64EncodedString(), d: ct.base64EncodedString()))
                }
                return try await http.uploadE2e(table: table, rows: envelopes)
            }
            let request = SyncUploadRequest(table: table, rows: rows.map { $0.mapValues(AnyCodable.init) })
            return try await http.upload(request).inserted
        } catch let SyncError.httpError(413, message) where rows.count > 1
                && !(message?.localizedCaseInsensitiveContains("quota") ?? false) {
            let mid = rows.count / 2
            return try await uploadInChunks(table: table, rows: Array(rows[..<mid]), dek: dek)
                 + uploadInChunks(table: table, rows: Array(rows[mid...]), dek: dek)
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

    /// Spec 035 — per-stream status: does the table hold rows/edits the next
    /// pass would upload? Mirrors `readDirtyRows`' taxonomy (`synced` flag,
    /// watermark, mutable dirty-stamp); status-only, never called mid-pass.
    func hasUnsyncedRows(table: String) async throws -> Bool
}

extension Array {
    /// Splits this array into chunks of the given size.
    func chunked(_ size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
