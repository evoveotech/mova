# 036 — Product-wide performance, CPU, battery & responsiveness programme

> **Status:** IMPLEMENTING
> **Branch:** `devin/036-performance-programme` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Make MOVA measurably faster, cooler and cheaper to run in daily use — on par with Apple Health,
Health Connect and WHOOP — by fixing **profiled, verified defects** in launch, background
processing, HealthKit/Health Connect traffic, BLE ingestion, persistence, analytics rescoring and
UI rendering. This spec is the engineering contract: every fix is a measurable bottleneck confirmed
by a Phase-1 static audit (8 parallel subsystem audits over the whole tree), gated by a measurable
baseline, and verified by a repeatable before/after measurement or a counter that an on-device run
can read out (strap-log `perf …` lines, `HealthSyncStats`, MetricKit `MetricKitLog` payloads).

This is a rolling programme spec: it names the full audited defect set as FRs, and each fix lands
independently on this branch, one measurable bottleneck at a time.

## User stories

- As a user, the app is usable quickly after cold launch and re-foregrounding, even with years of history.
- As a user, MOVA does not burn CPU or battery while idle — no periodic full-history rescoring, no
  all-table sync pulls, no unconditional Health write rewrites when nothing changed.
- As a user with a strap connected all day, background work is event-driven: new data lands, work runs;
  no new data, no work.
- As a user restoring an account to a new phone, the multi-million-row pull does not stall strap sync
  or take hours of CPU.
- As a user navigating Today / Sleep / Recovery / charts, screens render without redundant recomputation.

## Product reference

- Programme request: P0 product-wide performance & battery efficiency (user directive, 2027-01-01).
- Prior perf commits this spec MUST NOT duplicate: `df02841e34` (Live Activity throttle, ActiveWorkout
  snapshot throttle, keepalive 60 s W5/MG, 20 s scan time-box, flap-streak scan backoff, SyncWorker
  5-min backoff, FGS cached prefs), `f2b8ba7115`/#2406 (HistoryRefreshQueue, PendingRescore, persisted
  DayScanCacheFile, differential `hrWritten.v1` HR write-back, JSONEncoder upload fix),
  `f97fd4fbb0`/#2393 (hosted-sync echo loop + auth clears).
- Measurement surfaces already in-tree: `MetricKitLog` (iOS daily CPU/hang/exit payloads → strap log),
  `HealthSyncStats` (observer-wake/write counters), strap-log `perf … elapsedMs=` lines,
  `OSSignposter` in `IntelligenceEngine`, `--demo-seed`/`--demo-screen`/`--demo-hour` seeded harness.

## Functional requirements

Each FR is one audited, verified defect (file:line in `tasks/plan.md`). Landed one at a time.

### P0 — idle CPU / battery

- **FR-01: Analyze backstop must be able to skip under live HR.** The 30-min `analyzeRecent(force:false)`
  tick's fingerprint includes the live HR stream, which advances every second while the strap is worn —
  so it runs a full ~21-day rescore every 30 min forever, including in the bluetooth-central-kept-alive
  background process (admitted in `AppModel.swift`). Gate the idle tick on a scoreable-input watermark
  (offload/banked-history generation, edited-session marks, profile/config signature), not raw stream
  volume. Kotlin twin (`AppViewModel`/`analysisFingerprint`) has the same tautology — fix both.
- **FR-02: Hosted-sync light pull must skip unchanged tables.** `SyncCoordinator` light pull issues a
  `pull` per table (~43 + profile ≈ 46 TLS round-trips) every 30 min even when nothing changed;
  `hotPull` already skips via `status().lastUpdatedAt <= cursor`. Apply the same one-call `status()`
  pre-check to the light path on Swift (`SyncCoordinator.swift`) and Kotlin (`SyncCoordinator.kt`).
- **FR-03: Health write-back must be differential for vitals, sleep and workouts** (the `hrWritten.v1`
  pattern, extended): per-feature persisted written-manifest + content fingerprint; unchanged inputs →
  zero `deleteObjects`/`save`/`HKWorkoutBuilder` calls. Today `writeBack` runs all three writers on
  every `sync` — every uncoalesced observer wake, foreground `.active`, offload and BG refresh task.
- **FR-04: Sync-store write path must not compile per row.** `GrdbSyncLocalDataSource`:
  `upsertPulledRows` builds+prepares SQL per row (~2M/pass on deep restore) and `markSynced` runs a
  single-row `UPDATE` per uploaded row — all under the write lock that strap inserts queue behind.
  Prepare once per column-set/batch and re-bind (or chunked `IN` updates), plus a `PRAGMA table_info`
  cache. Also add a partial index `(synced, ts)` (or `WHERE synced = 0`) on the flagged stream tables —
  `readDirtyRows`' `WHERE synced = 0 ORDER BY ts DESC` is currently a full scan + sort per batch, and
  Room needs the twin index (parity contract).

### P1 — responsiveness / healthd cost

- **FR-05: Foreground catch-up must be interval-floored.** Every `.active` runs `health.sync(days:30)`
  (~15 aggregate queries + ingest + writeBack) + `repo.refresh()` + widget publish + watch push —
  the only trigger with no floor (BLE `requestSync(.foreground)` is floored at 90 s). Skip the Health
  catch-up when `lastSync` is younger than a floor (e.g. 10 min) unless an observer wake marked data
  pending; keep the rest (alarm check, widget publish) as-is.
- **FR-06: `Repository.refresh()` must be single-flight and coalescible.** Cold launch fires 2–3
  concurrent 4000-day passes (AppModel init task + `RootTabView.task` + scenePhase tail); every
  same-tab re-tap fires another (`reselectTab`); each pays the full ~15–30 store reads because
  `refreshGen` only orders publishing. Join callers onto the in-flight task (widest window wins) and
  floor repeat calls on a short interval when no `historyGeneration` advance occurred.
- **FR-07: `collectWorkouts` must not N+1.** Per foreground `sync` it serially awaits per-workout
  route/HR/steps queries (~4 healthd round-trips × ~30 workouts). Skip enrichment for workouts already
  imported unchanged (HK UUID + revision key) or bound the enrichment to workouts lacking a stored row.
- **FR-08: `collectRawHeartRate` must delta-read.** Every `sync` re-reads every raw HR sample in the
  30-day window (`NoLimit`) on the main actor. Persist a high-watermark ts per device; bound reads to
  it (small overlap for revisions).
- **FR-09: Offload decode passes must converge to one.** Swift: `Backfiller.ingest` full `parseFrame`
  per frame on the main actor just to classify METADATA, plus `rejectedHistoricalRecords` re-parses
  what `finishChunk` already decoded (~3 parses/frame); Android `finishChunk` runs ~5 decode passes
  per record. Byte-peek the type field for classification and thread the already-parsed frames into
  the reject/layout passes. Parity: same collapse on Kotlin.
- **FR-10: Rescore-pass repeated reads must be fingerprint-gated or hoisted.** `selfHealEditedStages`
  re-reads ~54 h of raw streams + re-stages EVERY edited night EVERY pass; `bandSleepStateSamples`
  fallback does 2 range scans + dedup per day on owners that can never emit the stream (WHOOP 4.0);
  Kotlin `analyzeGate` serializes but never coalesces (add a `PendingRescore`-style merge).

### P2 — contained wins

- **FR-11: `autoDetectScan`/`workoutRows` span extraction** must not read the whole workout table +
  run up to 300 `hrWindowStats` per refresh — a spans-only query + reconcile fingerprint gate.
- **FR-12: `applySmartAlarm`** must skip the BLE write burst when the armed epoch is unchanged and the
  last arm reached the strap (`lastArmSentEpoch`/`lastArmConnected` already stored).
- **FR-13: Rescore-tail writes must batch**: per-session `persistSessionMotion`/`persistSessionSleepState`
  each commit separately (~40 fsync-bound commits/pass); `upsertSleepSessions` read-before-write N+1;
  `isWhoop5RRSource` EXISTS misses its index (no deviceId column).
- **FR-14: Secondary screens must not root-observe `LiveState`** (Settings, Devices, DataSources,
  NotificationSettings, LabBook, AddDeviceWizard — full-screen rebuild per BLE packet); live rows
  move to leaf views. Neo `TodayHeart`/`HealthPage` same check.
- **FR-15: Hot-path per-row allocations**: `vitalReadingDateLabel` DateFormatter+Calendar per row;
  `ProfileAvatarView` JPEG decode in `body`; chart transforms in `body`/`init` under per-frame `@State`
  (TrainingLoadChart, SleepHRChart, FullDayChartView.neoPage, StrandDesign chart inits re-running on
  parent eval); `onBedtimeRunway`'s ~4000-element map per battery reading.
- **FR-16: Manual-workout strain O(n²)**: `captureWorkoutSample` pays O(n) `StreamFingerprint` + O(n)
  `strainUncached` per 1 Hz sample — incremental accumulator or the existing 30 s snapshot cadence.
- **FR-17: Watch `WatchLiveHR`** anchored query opens `anchor:nil` + `NoLimit` — decodes the whole HK
  HR store per glance open; bound the initial delivery.
- **FR-18: Remaining micro-defects**: `fetchTouchedDayWindow` decodes all new samples for a `min()`;
  per-row `authorizationStatus` IPC; `hrWritten.v1` full decode/re-encode per run; duplicate `status()`
  per deep pass; 2× full `repo.refresh()` per deep pull pass; `armBackfillTimeout` watchdog realloc
  per frame; `pendingAnchorEvents` unbounded; profile `PUT` per pass; Android FGS 1 Hz prefs read;
  `isWhoop5RRSource` index widening; `appleRows` full-history read per pass.

## Non-functional requirements

- **NFR-01 (baseline first):** every fix lands with a recorded before/after measurement — a repeatable
  harness number (simulator or package benchmark), a persisted counter/log line an on-device run can
  diff (HealthSyncStats, strap-log `perf` lines, MetricKit payload), or a query-count/wall-clock test.
  No fix merges on code review alone.
- **NFR-02 (no accuracy trade):** health metrics, sync consistency and historical calculations are
  preserved byte-for-byte. Diffs/skip gates must be impossible to produce a wrong value — a stale or
  hostile manifest may only miss, never mis-write (the `DayScanCacheFile` precedent).
- **NFR-03 (parity):** any change to stored values, schema, dedup keys or analytics output lands its
  Swift⇄Kotlin twin in the same change (index migrations, rescore gates, sync coordinator, offload
  decode). Platform-internal scheduling/coalescing may differ and must say so.
- **NFR-04 (regression guards):** each fix adds or updates a test that fails without it where the
  behaviour is unit-reachable; BG/UI-only behaviour gets a documented manual-validation step instead.
- **NFR-05 (targets, after baseline):** draft targets — cold launch P95 ≤ 2.5 s on iPhone 16-class
  hardware; warm launch ≤ 1.0 s; Today time-to-usable ≤ 1.5 s after store open; idle app-owned CPU
  ≤ 1 % background / ~0 % suspended; zero periodic rescoring pulls or unconditional writes with no
  new data; widget reloads only on real changes; no `cpu_resource_fatal` / `cpu_exception` diagnostic
  in 7 days of wear. Final targets are set from the measured baseline, not guessed.

## Scope and out of scope

In scope: `Strand/`, `StrandiOS*/`, `MOVAWatch*/`, `Packages/**`, `android/app/**`, sync/persistence/
analytics layers; DEBUG/always-on measurement instrumentation (signposts, counters, strap-log lines).
Out of scope: WHOOP-app feature parity work, `server/` internals (endpoint changes only if a client
fix requires one — none expected), BLE command additions (the safety contract binds), pixel-level
UI parity, and any change that trades metric accuracy for speed.

## Existing reusable components

- `hrWritten.v1` differential write-back manifest (`HealthKitBridge.swift`) — the pattern FR-03 extends.
- `HealthSyncStats` counters + `MetricKitLine`/`MetricKitLog` + strap-log `perf` lines — read-out surface.
- `HistoryRefreshQueue`, `PendingRescore`, `DayScanCacheFile`, `historyGeneration` — existing coalescing.
- `hotPull`'s `status()`-top skip (`SyncCoordinator.swift`) — the mechanism FR-02 reuses for light pull.
- `Repository.ensureStore` single-flight join — the shape FR-06 applies to `refresh()`.
- `FrameRouter` byte-peek pre-checks (`mirrorStrapConsoleIfPresent`) — the cheap classify FR-09 reuses.
- `BackfillPolicy.shouldRun(.foreground)` 90 s floor — the precedent for FR-05's interval.
- `--demo-seed`/`--demo-screen`/`--demo-hour` + `DemoDayHarness` — deterministic seeded measurement runs.
- `Tools/SleepBench` — repeatable compute harness over a real DB for scoring-path benchmarks.

## Affected source files

`Strand/App/AppModel.swift`, `Strand/Data/Repository.swift`, `Strand/Data/IntelligenceEngine.swift`,
`Strand/BLE/BLEManager.swift`, `Strand/BLE/LiveState.swift`, `Strand/BLE/OuraLiveSource.swift`,
`Strand/Collect/Backfiller.swift`, `Strand/Sync/{SyncCoordinator,GrdbSyncLocalDataSource,HostedSyncStore,HostedProfileSync,HostedSyncScheduler}.swift`,
`Strand/Screens/{SettingsView,DevicesView,DataSourcesView,MetricExplorerView,TrainingLoadChart,SleepHRChart,FullDayChartView,ProfileAvatarView,…}.swift`,
`StrandiOS/App/{StrandiOSApp,RootTabView}.swift`, `StrandiOS/Health/HealthKitBridge.swift`,
`MOVAWatch/WatchLiveHR.swift`, `Packages/WhoopStore/**` (migration + stores),
`Packages/StrandAnalytics/**` (extracted pure helpers only),
`android/app/src/main/java/com/mova/{sync,ble,ui,analytics,data,health}/**` (twin fixes).

## Cross-platform parity plan

- FR-01 (rescore gate), FR-02 (light-pull status check), FR-04 (index + batched statements),
  FR-09 (offload decode), FR-10 (Kotlin analyze coalescing), FR-16 (strain) — **both platforms**;
  byte-identical stored values; where pure logic is extracted (diff/fingerprint/manifest helpers),
  oracle-verify Swift→Kotlin per the parity contract.
- FR-03/05/06/07/08/12/17 — Apple-internal (HealthKit/SwiftUI/BGTask/Android-no-analogue or already
  mirrored differently); note the Health Connect writer must get the equivalent unchanged-skip if
  it has the same rewrite-everything shape (check `HealthConnectWriter`).
- No `.movabak` keys, dedup keys, or stored-value formats change.

## Measurable acceptance criteria

- **AC-01:** with live HR streaming and no new banked history, a 2 h observation window runs **zero**
  full-day-scan rescore passes (was: 4 per hour) — `HealthSyncStats`/strap-log evidence.
- **AC-02:** a signed-in sync pass with zero server-side changes issues ≤ 5 HTTP requests (was ~46) —
  counted by the client's request log / test double.
- **AC-03:** an unchanged Health window produces **zero** `deleteObjects`/`save`/`HKWorkoutBuilder`
  calls for vitals/sleep/workouts (was ≥5 per writeBack) — `HealthSyncStats` counter + unit test.
- **AC-04:** deep-pull ingest throughput: rows/sec on a fixed 100k-row fixture improves ≥ 3× vs
  baseline (prepared-statement batching) — measured harness.
- **AC-05:** `readDirtyRows` uses the `synced` index — `EXPLAIN QUERY PLAN` test on both platforms.
- **AC-06:** rapid re-foregrounds (< floor apart) run zero HealthKit aggregate queries and zero
  `repo.refresh()` read passes — counters in the harness.
- **AC-07:** cold launch runs exactly one `repo.refresh()` read pass — counter; P95 cold-launch and
  Today time-to-usable recorded on device (target set after baseline).
- **AC-08:** foreground `sync` performs ≤ 1 workout-enrichment query per *new* workout (was ~4 per
  workout per sync) — counter.
- **AC-09:** offload decode: ≤ 1 `parseFrame` per non-metadata frame, 0 per other frame — counter/test.
- **AC-10:** an edited-night rescore pass with unchanged streams performs zero raw-stream re-reads —
  counter.
- **AC-11:** no measurable metric change: identical daily scores/HRV/recovery before/after every fix
  (oracle or `DayResult` snapshot equality on seeded data).
- **AC-12:** on-device iPhone validation (requires the physical device): MetricKit daily payload shows
  no `cpu_resource_fatal`/`cpu_exception` across a 3+ day wear; strap-log `perf` lines recorded.

## Automated testing requirements

- `StrandTests` (local `xcodebuild … test` or `app-build.yml` dispatch — REQUIRED, no default CI):
  write-back manifest diff tests, foreground-gate tests, refresh single-flight tests.
- `swift test` in `Packages/WhoopStore` (migration/index + batched-statement tests) and
  `Packages/StrandAnalytics` (extracted pure helpers).
- `testFullDebugUnitTest` (Kotlin twins: SyncCoordinator light-pull skip, analyze coalescing, Room
  index migration, offload decode collapse) — `EXPLAIN QUERY PLAN` via Robolectric/fake where
  practical.
- `Tools/check.sh` full gate; `xcodebuild` Strand + MOVAiOS builds per app-target edit.

## Manual validation requirements

- iPhone simulator (seeded `--demo-seed`): cold launch, rapid foreground cycles, Today/Sleep/Recovery
  navigation, offload simulation — strap-log `perf` lines + counters recorded.
- **Physical iPhone (required for acceptance):** the programme's Phase-2/5 validation — Instruments
  Time Profiler + Energy + App Launch on the real device, MetricKit payload read-out after ≥3 days
  wear, thermal observation. Recorded in PROGRESS.md with device name/iOS/build.
- BLE-path fixes (FR-09, FR-12): which strap validated them must be recorded.
- Android: JVM tests + (if device available) a strapped day.

## Definition of Done

- Every landed FR has its before/after evidence recorded in `tasks/todo.md` and the PROGRESS row.
- Parity twins landed or explicitly waived per FR.
- `Tools/check.sh` green; `swift test` packages green; `testFullDebugUnitTest` green; Strand + MOVAiOS
  `xcodebuild` green; `StrandTests` executed and recorded.
- `docs/PROGRESS.md` row current with status, evidence, reviewer, next action.
- No push/merge without explicit user approval.
