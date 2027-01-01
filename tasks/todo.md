# Task list — 036 performance programme

Format per `planning-and-task-breakdown`: task / acceptance / verify / files. Evidence accumulates here.

## T00 — Baseline + harness
- [x] Audit: 8 subsystem audits → spec FR list (verified file:line in plan/spec)
- [x] Baseline capture (sim): seeded sim run — 4000-day rescore pass 21.7s elapsed / 11.9s CPU (strap log `re-score: done … 21712 ms`, `cpuShare=55%`); xctrace --launch hung at finalize, strap-log perf lines used instead
- [ ] Baseline capture (device): BLOCKED — iPhone offline; record in PROGRESS when connected
- Acceptance: repeatable numbers written here before first fix lands
- Verify: sim run logs; counters read out

## T01 — FR-01 rescore backstop gate (Swift + Kotlin) — DONE
- [x] `analysisFingerprint(cutoffSeconds:)` / `ANALYSIS_FINGERPRINT_CUTOFF_SQL`: completed-day frontiers via `rowid … ORDER BY rowid DESC LIMIT 1` (early-exit, not the O(N) `MAX(rowid) WHERE ts<c`); w7/tagged emit literal 0 (live ch6/7 RR would move them); `v6c|` prefix
- [x] Second watermark `mova.analyzeTickWatermark` advanced by every successful pass both platforms; `!force` tick gates on it; post-offload `skipIfUnchanged` keeps the FULL fingerprint (must stay sensitive to today's offloaded rows); forget/clear/reset paths clear both
- Evidence: ReadTests `testAnalysisFingerprintCutoffIgnoresInProgressDayRows` (live hr + live ch7 rr don't move it, completed-day insert does), HrFingerprintTest twin green, macOS build green
- Behaviour: idle tick now skips under live streaming; hosted-pull landed rows still witness via completed-day frontiers; first tick after upgrade runs once (no stored tick watermark) — safe
- Note: live streams confirmed to persist hr/rr/event only (Collector.flushStandardHR/realtime flush)

## T02 — FR-03 differential Health write-back — DONE (iOS + Android)
- [x] `HealthWriteback.contentSignature` (FNV-1a-64, process-stable) + per-feature write-plan signatures persisted as `hkWriteSig.{vitals,sleep,workouts}.v1`
- [x] Unchanged plan → zero deleteObjects/save/builder/orphan-scan; sig written only after successful save; untrusted workout reads (nil/truncated) bypass the gate; #1503 sweep clears affected sigs
- [x] `HealthSyncStats.recordWritebackSkipped(feature:)` + `planSkipped=` summary field
- Evidence: HealthWritebackTests 44/44 incl. 3 signature tests; MOVAiOS build green; HealthConnectLedgerTest + ExportPlanTest green
- Android twin: `HealthConnectLedger.contentSignature` (same FNV-1a constant + separator) + per-strap `hc.sig.<dev>.{vitals,sleep}` gates in `HealthConnectWriter` — unchanged day-records / sleep plans skip their upserts; retractions still run (ledger-dependent); HR stays frontier-incremental as before
- Note: workout sig reads RouteStore payloads once per row per pass (file IO only, no healthd); orphan reconcile skipped on unchanged — sig covers the `keeping` set so store removals still trigger it

## T03 — FR-04 sync write batching + synced index — DONE
- [x] GRDB migration v55 + Room v48/`MIGRATION_47_48`: drain index on every synced table (8 iOS, 10 Android). Shape differs by platform: iOS keeps PARTIAL `(synced, ts) WHERE synced = 0`; Android declares full `(synced, ts)` on the entities — Room's onUpgrade TableInfo validator rejects any migrated index absent from `@Entity` (would have crashed production v47→v48 upgrades), so the migration emits the entity-declared index and onCreate is covered by createAllTables. Name+columns identical → oracle reads them as one index (`iosAbsent` only on step/ppg drain index — no `synced` column on iOS)
- [x] `GrdbSyncLocalDataSource`/`RoomSyncLocalDataSource`: memoized `tableInfo` (LockedBox), chunked `markSynced` (900-var bound, `IS ?` NULL fallback), `cachedStatement` per column-set; Kotlin gained transaction wrapping (was per-row autocommit)
- Evidence: SyncDrainIndexTests 4/4 (exists/partial/EQP/drain), StrandTests 9/9, SyncDrainIndexMigrationTest + SchemaOracleTest + WhoopDatabaseUpgradeTest + full testFullDebugUnitTest (6414) green, macOS build green
- Note: found+fixed a production blocker — original partial-index migration failed Room's upgrade validator; realigned on `(synced, ts)` both platforms

## T04 — FR-02 status-gated light pull — DONE
- [x] `lightPullTargets(order:tops:cursors:)` pure helper both platforms; light pass fetches `status()` once (0.25s pacing bucket) then pulls only `top > highwater`; status failure → fail-open
- [x] `SyncHttpClient` gained `pacing`/`URLSession` injection seam for tests
- Evidence: SyncCoordinatorPullGateTests 6/6 macOS (incl. URLProtocol end-to-end: unchanged pass = 1 status + 0 pulls — before: ~43 pulls @2.05s ≈ 90s radio/30min); SyncCoordinatorLightPullTest green Android

## T05 — FR-05 foreground catch-up floor — DONE (iOS; Android already floored via `syncHealthConnectIfStale` user interval)
- [x] `HealthSyncRefreshCoordinator.catchUpDue(lastSync:pendingData:now:floor:)` — pure, macOS-testable; `HealthKitBridge.foregroundSyncFloor` = 10 min, `foregroundCatchUpDue(now:)` delegates
- [x] `observerDataPending` flag: set on coalesced stand-down (probe hit inside coverage) and when a wake found touched samples; cleared by every completed `sync` — pending wakes beat the floor
- [x] `.active` tail gates only `health.sync()`; refresh/widget/watch/alarm unchanged
- Evidence: HealthSyncRefreshCoordinatorTests 6/6 (never-synced/inside/past/pending-beats-floor/backwards-clock), MOVAiOS build green

## T06 — FR-06 refresh() single-flight + floor — DONE (iOS; Android is Room-Flow reactive, no refresh() twin)
- [x] `refreshPass` extracted; `refresh(days:)` wraps it single-flight — covered callers join the in-flight task, a wider caller waits then runs its own pass
- [x] `dataVersion` commit witness (`noteDataCommit`) marked at every commit→refresh site: hosted pull, drain-owed, backfill, health.sync, observer ingest, rescore heal, workout upsert, WHOOP/Xiaomi/Apple-Health/shortcut imports
- [x] `refreshIfUnrefreshed` floored variant skips the whole read pass while dataVersion unmoved; applied to `reselectTab` + `RootTabView.task` + `refreshAfterAppleHealthSync`'s internal refreshes; `loadFireCounts["refreshPass"]` DEBUG counter
- Evidence: RefreshSingleFlightTests 5/5 (join-1-pass, narrower-covered, floor-no-commit, commit-rearms-once, unconditional-never-floors), MOVAiOS + macOS builds green

## T07 — FR-07+08 workout N+1 + raw-HR watermark — DONE (iOS)
- iOS: `collectWorkouts` enrichment ledger (HK uuid → cheap-field `contentSignature`); ledger hit +
  stored row reuses verbatim, else route/HR/steps reads run. Raw-HR read bounded by persisted
  per-device high-watermark (`hkRawHrWatermark.v1.<id>`) − `rawHrOverlapSeconds`; advances only on
  read+insert success. Pure decision core in shared `Strand/Data/WorkoutEnrichmentLedger.swift`;
  counters `workoutsEnriched/Reused`, `rawHrReads(+bounded)` in `HealthSyncStats`.
- Android: NO twin needed — HC changes-token delta-sync already narrows re-reads to earliest
  touched day ("nothing changed" skips the pass entirely); iOS had neither bound.
- Evidence: `WorkoutEnrichmentLedgerTests` 7/7 (sig deterministic, every cheap field moves it,
  missing≠zero, hit+stored row reuses, sig-miss re-enriches, ledger-hit-no-row re-enriches,
  sport-keyed), MOVAiOS + Strand builds green
- Files: `HealthKitBridge.swift`, `WorkoutEnrichmentLedger.swift`, `HealthSyncStats.swift`

## T08 — FR-09 offload decode dedup — DONE (code), on-strap validation PENDING
- iOS: `ingest` byte-peeks via `frameTypeName` (full parse only for METADATA); `finishChunk`'s
  single `parsed` pass now feeds `rejectedHistoricalRecords(frames, parsed:family:)` (new overload,
  shared `rejectedHistoricalRecordsImpl`). `metaParse` seam added for the count test.
- Android twin: `Framing.frameTypeName` added; `ingest` same peek; `decodeHistorical` accepts
  `checked:`; `extractHistoricalStreams` + `rejectedHistoricalRecords` accept `parsedFrames:`/`decodes:`
  and Backfiller computes each ONCE (was ~5 decode passes/frame: extract + census + SpO2 + reject).
- Evidence: `testIngestParsesOnlyMetadataFrames` (1 parse for METADATA, 0 for N records, rows still
  persist); `testPreParsedOverloadYieldsIdenticalRejectSet` over the real frames.json corpus BOTH
  families (18/18 RejectedHistoryTests); Kotlin 8/8 incl. overload-equivalence + frameTypeName
  tests; Strand + MOVAiOS builds green; testFullDebugUnitTest green
- On-strap validation: PENDING — iPhone offline, BLE path; record device + firmware when run
- Files: `Backfiller.swift`, `HistoricalStreams.swift` (Swift pkg), `Framing.kt`,
  `HistoricalStreams.kt`, `Backfiller.kt`

## T09 — FR-10 rescore repeated reads — DONE
- [x] Self-heal witness gate: per-edited-night fingerprint (`dayStreamFingerprint`+`hrFingerprint` over the padded night window) persisted (UserDefaults / `MovaPrefs.selfHealWitness`); identical witness → `restageFromRaw` skipped; new raw row re-arms. Unedited nights never touch the gate (Swift `Repository.selfHealEditedStages`; Kotlin `SleepStageHealer` via `healWitnessGet/Set` closures wired at the 3 `analyzeRecent` call sites)
- [x] Band-state fallback gate: `bandSleepStateSamples` persisted-state scans only run when `ownerFamily == .whoop5` (Swift) / `DeviceFamily.WHOOP5` (Kotlin, reusing `cacheFamilyByOwner`) — WHOOP 4.0 can never emit band sleep state
- [x] Android re-score coalescing: `analyzeRecent` callers finding a pass in flight merge into ONE trailing request (max `maxDays`, OR'd `preserveUnscoredHistory`) and await its result — no dropped window, no serialized duplicate passes (mirrors Swift `PendingRescore.merge`)
- Evidence: SelfHealWitnessTests 2/2 Swift + SleepStageHealerTest twin green; Strand macOS build SUCCEEDED; MOVAiOS SUCCEEDED; testFullDebugUnitTest green (6414)

## T10 — FR-11 autoDetect/workout spans + reconcile gate — DONE
- [x] `WhoopStore.workoutSpans` + `WhoopDao.workoutSpans` (startTs,endTs,source projection); `Repository.savedWorkoutSpans`/`WhoopRepository.savedWorkoutSpans` replace `workoutRows()`/6-query union inside `autoDetectScan` — exclusion set, no row decode, no reconcile. Kotlin's `mergeAutoDetectSavedRows` retired
- [x] Reconcile witness gate (iOS): FNV over dataVersion+ids+profile+eligible-row fields; settled rows skip reads entirely on hit (tombstone `settledRead` so `minSamples` misses don't re-query); `reconcileLiveTailSec=300` recency carve-out for live-flush tails. Android unchanged — its fill is screen-scoped + Today footer already signature-gated
- Evidence: WorkoutSpansTests 1/1, ReconcileWitnessTests 5/5, Strand macOS build + Kotlin compile green

## T11 — FR-13 rescore-tail write batching — DONE
- [x] Swift `WhoopStore.persistSessionSignals` (one `syncWrite` for both series maps) replaces ~2×sessions per-pass commits in `IntelligenceEngine` rescore tail; Kotlin `WhoopDao.updateSessionSignals` (@Transaction) + `WhoopRepository.persistSessionSignals` twin in `IntelligencePersistence`
- [x] `upsertSleepSessions` read-before-write N+1 hoisted both sides: Swift `storedSleepSessions` chunked-IN batch reader; Kotlin `dao.sleepSessions(deviceId, starts)` chunked inside `transactor.run`
- [x] `idx_rrInterval_deviceChannel` (deviceId, srcChannel, tsSuspect) added: GRDB `v56-rr-device-channel` + Room entity index + `MIGRATION_48_49` (`RR_DEVICE_CHANNEL_INDEX_SQL`) — covers `isWhoop5RRSource`/`hasWhoop5RrSource` EXISTS (was scanning all straps' tagged beats) and flag-filtered scorable reads; `rrInterval_source_suspect` kept (fingerprint global counts); oracle JSONs updated both copies (roomVersion 49, grdbMigrations +v56); committed `49.json`
- Evidence: WhoopStore 672/672 (incl. SchemaOracle), RrDeviceChannelIndexMigrationTest 3/3 + chain/upgrade/oracle tests green, Strand macOS build SUCCEEDED, Kotlin compile green

## T12 — FR-14 LiveState root-observation — DONE
- [x] SettingsView: `live` env removed — strapCard/strapNameControl/pill helpers take `live:` param; `SettingsLiveHost` leaf owns the subscription
- [x] DevicesContent: `live` env removed — `card(for:live:)` param'd (nil for inactive rows); `LiveCardHost` leaf on the active row + `DevicesReconnectGuide` leaf; wizard sheet gets `model.live`
- [x] DataSourcesView: `live` env removed — `liveCard(live:)` + broadcast "Sharing N bpm" via `DataLiveHost` leaf; `logImport` → `model.live.append`; ALSO fixed the never-assigned `broadcastLogSink.live` (HR-out log lines now actually reach the strap log)
- [x] NotificationSettingsView: `live` env removed — pill/test-buzz via `NotifLiveHost` leaves
- [x] LabBookView: `live` env removed — action-only `live.append` via `LabBookLiveRef` weak box + `LabBookLiveRefBinder` zero-size leaf
- [x] AddDeviceWizard: dead `@EnvironmentObject var live` removed (init param already supplies it)
- [x] Neo pages verified already leaf-structured (HealthSyncBlock, TodayHeartNow/Empty, DeviceSyncBlock, SettingsStrapBlock, DataStrapBlock/DataShareStatus, PowerSaving*, AutomationsBondNote, AlarmStrapCheck) — no changes
- Deferred same-class candidates (live-purpose screens, outside FR-14's enumerated set): BreathingView (live.bonded/worn ~8 sites), IntervalTimerView (live.bonded ×4), HRVSnapshotView (legit — captures live R-R), LiveView (legit)
- Evidence: Strand macOS + MOVAiOS builds SUCCEEDED
- Report note: `@EnvironmentObject var model` (AppModel) still rebuilds subscribers per `bpm` publish — change-guarded so ~1 Hz only while HR actually changes; AppModel publish granularity is a separate candidate beyond FR-14's scope

## T13 — FR-15 Hot-path per-row allocations — DONE
- [x] `vitalReadingRows`: DateFormatter+Calendar per row → hoisted to one pair per projection + private label overload (Swift `MetricExplorerView`, Kotlin `HealthVitalDetailLogic` twin); VitalReadingsTableTests 10/10 — labels byte-identical
- [x] `ProfileAvatarView.decodedImage`: JPEG decode per `body` eval → single-entry byte-keyed memo (`DecodeCache`); Today header was re-decoding at live-HR cadence. (Android twin already snapshot-memoizes via `ProfileAvatarStore.bitmap` — no change needed.)
- [x] `TrendChart` (StrandDesign): sort+bucket+TrendSlots+avg+min/max in `init` per parent eval → fast-path isSorted check + `Prepared` @State memo keyed on (points, window, neo, valueRange); `TrendPoint`/`TrendSlots` now Equatable
- [x] `OverviewHRChart` (StrandDesign): same pattern — fast-path sort + `Prepared` memo keyed on (points, zoomBounds!=nil, valueRange)
- [x] `TrainingLoadChart`: ctl/atl minMaxBucketed + maxY per `body` eval (incl. per-frame `hoverX`) → extracted `TrainingLoadChartContent` as `.equatable()` child; `Row` now Equatable
- [x] `SleepHRChart`: ~550-point Canvas redraw per `hoverX` frame → extracted `SleepHRChartCanvas` `.equatable()` child; `SleepInterval` now Equatable
- [x] `FullDayChartView.neoPage`: `displayPoints` °F map per `zoomDomain` frame → `displayCache` memo keyed on (reads, fahrenheit); `reads` bumped cross-platform now
- [x] `onBedtimeRunway` ~4000-element map per battery reading: `typicalSleepHoursCached()` keyed on `repo.refreshSeq` (Swift AppModel); Kotlin → `NotifyDayState.typicalSleepHours` memoized under existing days-identity `NotifyDayStateCache`
- Evidence: Strand macOS + MOVAiOS builds SUCCEEDED; Kotlin compileFullDebugKotlin + filtered unit tests green; VitalReadingsTableTests 10/10
- Report note: chart changes are render-path only (no stored values) — platform-internal scheduling per NFR-03; manual-validation: hover a TrendChart/OverviewHRChart + drag-zoom Deep Timeline to confirm no visual regression

## T14 — FR-16 Manual-workout live strain O(n²) — DONE
- [x] `StrainScorer.LiveStrainAccumulator` (Swift `StrainScorer.swift` + Kotlin `StrainScorer.kt` twins): O(1)-per-sample TRIMP accumulation — append rewrites only the previous tail's duration term; same gates (`minReadings`/`minSparseReadings`+`minSpanSeconds`, `effMax > restingHR`) and same `trimpToStrain` log-map as `strain(_:)`
- [x] `ActiveWorkout.strainAcc` field + `captureWorkoutSample` rewire both platforms; configKey detects mid-session settings change, count guard self-heals rehydrate desync by folding `samples` once
- [x] Regression tests pin incremental==batch (non-uniform stream: 1 Hz + 30 s banked + 300 s dropout + zero-gap dup): Swift `LiveStrainAccumulatorTests` 5/5, Kotlin `LiveStrainAccumulatorTest` green
- Evidence: Strand macOS + MOVAiOS builds SUCCEEDED; `swift test --filter LiveStrainAccumulatorTests` 5/5; `testFullDebugUnitTest --tests LiveStrainAccumulatorTest` green
- Report note: display-scoped only — `endWorkout` still re-scores at full fidelity, so stored strain is unaffected; live estimate may differ from batch by last-ulp summation order

## T15 — FR-17 Watch `WatchLiveHR` anchored query — DONE
- [x] `HKAnchoredObjectQuery` initial delivery bounded to `forwardBatchSize` (was `HKObjectQueryNoLimit` → decoded the whole HK HR store per glance open). A limited anchored query returns the most-recent samples — exactly what the readout + forward batch want; updateHandler streams from there.
- Evidence: MOVAiOS build SUCCEEDED (MOVAWatch is a scheme dependency). No Kotlin twin — watchOS-only.
- Manual validation: open the watch glance — HR readout + forward batch still work, HK decode bounded.

## T16 — FR-12 alarm re-arm — BLOCKED (iPhone offline, BLE validation)

## T17 — FR-18 micro-defects — DONE
- [x] `fetchTouchedDayWindow` decoded all new samples for a `min()` → anchored query bounded to `anchorPageLimit` (4096); a full page falls back to the 31-day `oldestRelevant` floor (correct + bounded). Kotlin's `touchedDays` reuses materialized rows — no twin defect.
- [x] Per-row `authorizationStatus` healthd IPC in `writeWorkouts` (3/row in write loop + 1/row in sig loop) → `energyAuthed`/`routeAuthed` hoisted, distance auth memoized per `HKQuantityTypeIdentifier`
- [x] `hrWritten.v1` unbounded manifest: `mergeWrittenMap` carried every sub-`below` entry forever (~full HR history decode/encode per run) → pruned below `rewriteStart - hrWriteWindowBack` (48 h); unreachable entries can never be re-consulted (windows open at `cursor - 48 h`)
- [x] Duplicate `status()` per deep pass (`HostedSyncStore` meter + `hotPull` re-fetch) → `SyncCoordinator.knownStatus` init param; Kotlin twin (`HostedSyncController` → `SyncCoordinator.knownStatus`)
- [x] 2× `repo.refresh()` per deep pull pass (hot-phase notify + end notify, end counted hot rows) → end-of-pass `movaHostedSyncApplied` only when the backlog drain added rows after hot-done. No Kotlin twin (Room flows emit automatically)
- [x] `armBackfillTimeout` work-item alloc + asyncAfter per offload frame → persistent `DispatchSourceTimer`, deadline re-scheduled per frame. Android already used one reusable `Runnable`
- [x] `pendingAnchorEvents` unbounded → `parkAnchorEvent` caps at 4096, evicts-oldest through the same wall-clock fallback the teardown drain uses (never silently dropped). Kotlin twin `parkAnchorEvent`
- [x] Profile `PUT` per pass → skipped when `merge(local, remote) == remote` (server already holds every winning field). Swift `HostedProfileSync` + Kotlin `ProfileSync.syncOnce`
- [x] Android FGS 1 Hz `MovaPrefs.illnessWatch` SharedPreferences read → cached + `OnSharedPreferenceChangeListener` refresh (same pattern as `alarmPrefsListener`)
- [x] `appleRows` full-history read: `healthConnectImportDays` set read every HC row ever imported for membership within [oldestDay,newestDay] → bounded to the scored window (Swift + Kotlin). The `appleRows` trailing-baseline read stays full — watchRecoveries' baseline is deliberately trailing
- [x] `isWhoop5RRSource` index widening — already covered by FR-13's `idx_rrInterval_deviceChannel` (deviceId, srcChannel, tsSuspect); windowed queries use the (deviceId, ts) PK prefix
- Evidence: Strand macOS + MOVAiOS builds SUCCEEDED; StrandAnalytics 2077/2077; Kotlin compile + analytics/sync/ble tests green
