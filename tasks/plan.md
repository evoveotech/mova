# Implementation Plan: 036 — Performance programme

## Overview

Audit → baseline → fix → re-measure, one defect at a time, per `specs/036-performance-programme.md`.
Eight parallel subsystem audits produced a consolidated defect list; every FR below carries its
verified file:line evidence. Fixes are ordered by (battery/CPU impact × blast radius × boundedness).

## Baseline & measurement harness (lands first)

- Simulator baseline: `MOVAiOS` Debug build on iPhone 17 Pro Max sim (`--demo-seed`), strap-log +
  counter read-out. Device baseline is recorded when the physical iPhone is connected (BLOCKED: offline).
- Counters/read-out already in tree: `HealthSyncStats`, strap-log `perf` lines, `MetricKitLog`.
- Per-fix evidence goes in `tasks/todo.md` + PROGRESS row.

## Task list

### Phase 1 — idle CPU / battery (P0)

- [ ] **T01 FR-01 — rescore backstop gate (Swift+Kotlin).** Scoreable-input watermark instead of
  stream-volume fingerprint for the 30-min tick. `Strand/App/AppModel.swift:546-588`,
  `Strand/Data/IntelligenceEngine.swift:916-948`; `android/.../AppViewModel.kt:1249-1387`.
- [ ] **T02 FR-03 — differential Health write-back (vitals/sleep/workouts).** Persisted written-manifest
  + content fingerprint per feature, mirroring `hrWritten.v1`. `StrandiOS/Health/HealthKitBridge.swift:940-1538`.
  Check `HealthConnectWriter` for the twin shape.
- [ ] **T03 FR-04 — sync write path batching + `synced` index (GRDB+Room).**
  `Strand/Sync/GrdbSyncLocalDataSource.swift:59-239`; `Packages/WhoopStore` migration;
  `android/.../data/` Room migration + DAO twin.
- [ ] **T04 FR-02 — status()-gated light pull (Swift+Kotlin).**
  `Strand/Sync/SyncCoordinator.swift:127-186`; `android/.../sync/SyncCoordinator.kt:103-129`.

### Phase 2 — responsiveness / healthd (P1)

- [ ] **T05 FR-05 — foreground catch-up floor.** `StrandiOS/App/StrandiOSApp.swift:410-426`,
  `StrandiOS/Health/HealthKitBridge.swift:525` (`sync(days:30)`); floor vs `lastSync`, plus a
  pending-data flag from `syncFromObserver`.
- [ ] **T06 FR-06 — `Repository.refresh()` single-flight + floor.**
  `Strand/Data/Repository.swift:959-…`, `Strand/App/AppModel.swift:517`,
  `StrandiOS/App/RootTabView.swift:120-127,208`, `Strand/App/RootView.swift:305`.
- [ ] **T07 FR-07+08 — workout N+1 + raw-HR watermark.**
  `StrandiOS/Health/HealthKitBridge.swift:765-770,1744-1768,1877-2087`.
- [ ] **T08 FR-09 — offload decode dedup (Swift+Kotlin).**
  `Strand/Collect/Backfiller.swift:371-385,657-671`; `Strand/BLE/BLEManager.swift:2462,2508-2517,6219-6362`;
  `Packages/WhoopProtocol/.../HistoricalStreams.swift:109-178`; `android/.../Backfiller.kt:404-665`.
- [ ] **T09 FR-10 — rescore repeated reads.** `selfHealEditedStages` fingerprint gate
  (`Strand/Data/IntelligenceEngine.swift:2169`, `Repository.swift:1807-1877`);
  `bandSleepStateSamples` hoist (`:1534-1538,3565-3588`); Kotlin `analyzeGate` PendingRescore merge
  (`IntelligenceEngine.kt:62,430-474`).

### Phase 3 — contained wins (P2)

- [ ] **T10 FR-11** autoDetectScan spans-only + reconcile fingerprint (`Strand/Data/Repository.swift:2860-2995,3419`).
- [ ] **T11 FR-12** smart-alarm armed-epoch dedup (`Strand/App/AppModel.swift:1686-1715`, `BLEManager.swift:4118-4159`).
- [ ] **T12 FR-13** rescore-tail batch commit + `upsertSleepSessions` prefetch + `isWhoop5RRSource` index
  (`IntelligenceEngine.swift:2943-3008`, `MetricsCache.swift:238-267`, `Whoop5RRReadPolicy.swift:122-124`, `Database.swift`).
- [ ] **T13 FR-14** leaf `LiveState` observation on secondary screens (+ Neo check).
- [ ] **T14 FR-15** per-row formatter/decoder/allocation fixes + chart-transform hoisting.
- [ ] **T15 FR-16** manual-workout strain incremental/throttle (`AppModel.swift:1101-1114`, `StrainScorer.swift:482-519,693`).
- [ ] **T16 FR-17** `WatchLiveHR` bounded anchored query (`MOVAWatch/WatchLiveHR.swift:95-98`).
- [ ] **T17 FR-18** micro-defect batch (documented in todo.md; each still verified).

## Risks and mitigations

| Risk | Impact | Mitigation |
|------|--------|------------|
| Skip-gate hides a real change → stale UI/metrics | High | Gates use persisted persisted-input fingerprints that can only miss (never mis-score); AC-11 score-equality check on seeded data. |
| Parity drift on schema/index (`synced` index) | Med | GRDB + Room migrations in same task; schema-oracle tests. |
| Refresh floor masks a needed update | Med | Floor keyed on `historyGeneration`/pending flags, not wall time alone; writes still trigger their own refresh paths. |
| Device unavailable for Phase-2 profiling | High (acceptance) | Sim + counters now; AC-12 records device validation when connected. |

## Open questions

- FR-05 floor value (60 s vs 600 s) — pick after measuring one foreground sync's cost; the BLE
  precedent is 90 s, Health catch-up is heavier → 10 min draft.
- Whether `workoutType` honours `.hourly` observer delivery (subagent flagged unverifiable in code).
