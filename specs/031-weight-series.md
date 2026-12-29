# 031 — Weight as a measurement series

> **Status:** IMPLEMENTING
> **Branch:** `devin/031-weight-series` · **Depends on:** 028 (Lab Book store idiom), 027 (`GoalProgress`) · **Roadmap:** [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) — F4

## Objective

Port the noop_forge weight stack's thin slice: body weight becomes a real **measurement
series** — a first-class `bodyWeightEntry` table the user can add to, edit, and delete —
instead of a single profile scalar plus whatever the Health imports happen to carry.
Manual weigh-ins union with the HealthKit / Health Connect series per day (manual wins),
and a pure trend summary produces the readout (latest, trend, 7/30-day deltas, weekly
rate). Source: `noop-upstream` `BodyWeightStore.swift`, `WeightSeries.swift`,
`WeightTrendSummary.swift`, and the `GoalMeasure`/`GoalMilestones` pieces it composes.

## User stories

- As a user, I can log a weigh-in (today or a past day), edit it, and delete it.
- As a user, I see my weight chart combine manual entries with Apple Health / Health
  Connect readings, my own entries winning when both exist for a day.
- As a user, I see a trend weight (EWMA) and weekly rate, not just noisy raw scale
  readings.
- As a user with a MOVA account, my weigh-ins sync to the hosted backend and follow me
  across devices.

## Product reference

- [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F4 (port order:
  schema → pure logic → repo → UI per shell → sync/backup contracts → i18n → gates).
- Fork sources (read via `git show noop-upstream/main:<path>`):
  - `Packages/WhoopStore/Sources/WhoopStore/BodyWeightStore.swift` — table, row,
    idempotent ops, `metricSeries` re-projection.
  - `Packages/StrandCore/Sources/StrandCore/WeightSeries.swift` — union resolver.
  - `Packages/StrandAnalytics/Sources/StrandAnalytics/WeightTrendSummary.swift` —
    trend readout composing `GoalMeasure`/`GoalMilestones`.
  - `Packages/StrandAnalytics/Sources/StrandAnalytics/GoalMilestones.swift` —
    `observedRatePerDay` least-squares fit.

## Functional requirements

- FR-01 **Schema (GRDB `v53-body-weight` / Room `46`).** New table `bodyWeightEntry`
  (Swift) / `body_weight_entry` (Room entity `BodyWeightEntry`):
  `id TEXT PK`, `deviceId TEXT NOT NULL`, `day TEXT NOT NULL` (yyyy-MM-dd projection
  key), `takenAt INTEGER NOT NULL` (epoch **seconds**), `weightKg REAL NOT NULL`,
  `source TEXT NOT NULL`, `note TEXT NULL`, `waterMark TEXT NULL`.
  UNIQUE index `(deviceId, takenAt, source)` (idempotent re-log) +
  index `(deviceId, takenAt)` (ordered history reads). Additive only — no existing row
  touched.
- FR-02 **Row + store ops.** `BodyWeightRow` (Swift, raw-`Row` decode idiom from
  `LabMarkerRow`) / `BodyWeightEntry` + `BodyWeightDao` (Kotlin). `Source` vocabulary
  `{manual, appleHealth (reserved), imported}`; `WaterMark` vocabulary
  `{creatineStarted, creatineStopped, period, saltyOrParty, newMedicine}` — both stored
  as raw strings so a future source/mark needs no migration. Ops on `WhoopStore` /
  `WhoopDatabase`: `upsertBodyWeights`, `bodyWeights(deviceId)`, `bodyWeights(deviceId,
  from, to)`, `bodyWeightById(id)`, `deleteBodyWeight(id)`, `replaceBodyWeight(id, row)`.
- FR-03 **metricSeries projection.** Every write re-projects the affected day(s) into
  `metricSeries` under source id `mova-weight`, metric key `weight`, latest-per-day —
  mirrors `LabMarkerStore`'s `lab-book` projection exactly. `replaceBodyWeight`
  re-projects both the day being left and the day being entered, in one transaction.
  The HealthKit import's own `apple-health` / `health-connect` weight series are NOT
  copied into `bodyWeightEntry` (they would diverge — the union reads them directly).
- FR-04 **Union resolver (pure twin).** `WeightSeries` in `Packages/StrandAnalytics` +
  `com.mova.analytics`: types `WeightSource`, `WeightPoint`, `WeightEntry`,
  `WeightDisplayTier`; functions `merge(manual, imported)` (per day, a `mova-weight`
  point wins over `apple-health`/`health-connect` — both phone stores feed one imported
  tier), `mergeEntries` (full history list for the page), `displayWeight` (tier order
  trend → measured → profile, with the fork's >10 kg plausibility floor).
  (The fork's `currentWeight` was ported then cut: it had no production caller —
  the parity ledger's `test-only-callsite` rule removed it on both platforms.)
- FR-05 **Trend math (pure twin).** `WeightTrendSummary` in StrandAnalytics +
  `com.mova.analytics`: `WeightTrend{latestKg, latestAt, trendKg, isTrendReliable,
  change7d, change30d, ratePerWeekKg, readingCount}` + `summarize(points, now, tz)`.
  Composes the newly-ported `GoalMeasure` subset (`TrendCfg`, `weightTrend` = bounds
  25–400 kg / half-life 10 days, `isPlausible`, `smoothedSeries(dated:)`,
  `trendReliableAfter` = 4) and `GoalMilestones` subset (`Sample`,
  `minimumRateDays` = 14, `minimumRatePoints` = 8, `rateWindowDays` = 28,
  `observedRatePerDay` least-squares slope). Port those two files as documented
  *subsets* — only the members this spec needs; their remaining fork surface is
  follow-on goal-tracking work.
- FR-06 **Repository facade.** `Repository` (Strand/Data) + `WhoopRepository` twins:
  `weightSeries()` (union: own `mova-weight` + `apple-health`/`health-connect`
  `metricSeries` "weight"), `weightEntries()`, `weightSummary()`,
  `logWeight(kg, at, note, source, waterMark)`, `updateWeight(id, kg, at, note,
  waterMark)`, `deleteWeight(id)`.
  (The fork's `setTodayWeight` setter was ported then cut with `currentWeight` for the
  same `test-only-callsite` reason — no production surface writes today's scalar.)
- FR-07 **Surfaces.** Weight card on each shell's Health overview showing the union
  series + trend readout + entry UI (add / edit / delete weigh-in):
  macOS + iOS-classic `Strand/Screens/AppleHealthView.swift` (weight stat tile +
  chart card), iOS Neo `StrandiOS/Neo/AppleHealthPage.swift` (weight tile → page),
  Android `HealthScreen`/`HealthOverview` weight row → detail sheet. Entry UI gates
  delete/edit on `WeightEntry.isEditable` (own-source rows only).
- FR-08 **Sync contract.** `body_weight_entry` is mutable user data → join
  `SyncStreams.mutable` (`Strand/Sync/SyncModels.swift`), `SyncModels.kt` `MUTABLE`,
  `TableRegistry.java` (`id`, `device_id`, `day`, `taken_at`, `weight_kg`, `source`,
  `note`, `water_mark`; dedup key `id`), and a new server Flyway migration
  `V20__mobile_schema_parity_v53_r46.sql` adding the table with the mobile-mirrored
  `(user_id, …)` indexes + RLS + MV refresh per the V15 idiom.
- FR-09 **Backup contract.** `.movabak` enumerates tables via `sqlite_master` — the new
  table crosses automatically; verify round-trip. Profile `weightKg` stays in
  `BackupSettings` unchanged (it remains the manual-default tier of `displayWeight`).
- FR-10 **i18n.** All new user-visible strings (card title, trend labels, entry sheet,
  water-mark picker, delete confirmation) × 12 locales in `Localizable.xcstrings` +
  Android `strings.xml` per locale.
- FR-11 **waterMark.** Stored (durable contract) and selectable in entry UI; the thin
  slice does NOT yet consume it in trend/energy filtering — recorded as follow-on.

## Non-functional requirements

- NFR-01: Parity — DDL column order identical Room ⇄ GRDB ⇄ server; dedup keys
  platform-neutral; oracle-verified byte-identical `merge`/`summarize` math.
- NFR-02: All projection writes are idempotent and single-transaction; the
  `metricSeries` projection can never drift from `bodyWeightEntry` rows.
- NFR-03: No behavior change to HealthKit/Health Connect import paths — their
  `metricSeries` writes stay untouched.

## Scope and out of scope

In scope: table + row + store ops + union resolver + trend summary + repo facades +
per-shell weight surface + entry UI + sync/backup registration + i18n + tests.
Out of scope: the fork's `WeightTracker` (settings, events, forecasts, milestones,
reminders — 617-line surface), `BodyweightTimeline`, `WeightTrackerPreparation`,
`CoreWeight` JNI ops, HealthKit **write-back** of manual entries (`writeWeight` /
`WeightLogNotification` — follow-on), water-mark consumption in the energy model, and
any change to the Health import paths.

## UI wireframe

```text
Health overview — Weight card (all shells)
┌─────────────────────────────────────┐
│ Weight                    82.4 kg   │  ← displayWeight tier (trend→measured→profile)
│ Trend 82.1 kg · −0.3 kg/wk          │  ← WeightTrend readout
│ ▁▂▃▅▃▂▃▅▆▅  (union series chart)    │  ← mergeEntries history
│ [Log weigh-in]                      │  ← entry UI: kg, date, note, water mark
└─────────────────────────────────────┘
```

## Existing reusable components

- `Packages/WhoopStore/…/LabMarkerStore.swift` — THE store idiom to mirror (raw-Row
  decode, natural-key upsert, metricSeries re-projection).
- `Packages/StrandAnalytics/…/GoalProgress.swift` — existing `GoalWeek`/civil-time
  conventions; `CivilDate`/`LocalCivil` for day keys and tz handling.
- `Strand/Sync/SyncModels.swift`, `android/…/sync/SyncModels.kt`,
  `server/…/TableRegistry.java` — stream registration points.
- `Repository` extension-file convention (`Repository*.swift` facades).
- `Strand/Screens/AppleHealthView.swift` weight tile/chart; `StrandiOS/Neo/
  AppleHealthPage.swift` weight `DataChartTile`; Android `HealthScreen` weight row.

## Affected source files

- `Packages/WhoopStore/Sources/WhoopStore/Database.swift` — `v53-body-weight` migration
- `Packages/WhoopStore/Sources/WhoopStore/BodyWeightStore.swift` — NEW (row + ops)
- `Packages/StrandAnalytics/Sources/StrandAnalytics/GoalMeasure.swift` — NEW (subset)
- `Packages/StrandAnalytics/Sources/StrandAnalytics/GoalMilestones.swift` — NEW (subset)
- `Packages/StrandAnalytics/Sources/StrandAnalytics/WeightTrendSummary.swift` — NEW
- `Packages/StrandAnalytics/Sources/StrandAnalytics/WeightSeries.swift` — NEW
- `Strand/Data/RepositoryWeight.swift` — NEW (facade)
- `Strand/Screens/AppleHealthView.swift`, `StrandiOS/Neo/AppleHealthPage.swift` + entry
  sheet — UI
- `Strand/Sync/SyncModels.swift` — `body_weight_entry` → mutable
- `Strand/Resources/Localizable.xcstrings` — new keys × 12 locales
- `android/app/src/main/java/com/mova/data/` — entity + DAO + Room `46` + repo ops
- `android/app/src/main/java/com/mova/analytics/` — `WeightSeries.kt`,
  `WeightTrendSummary.kt`, `GoalMeasure.kt`, `GoalMilestones.kt` — NEW
- `android/app/src/main/java/com/mova/ui/HealthScreen.kt` (+ entry sheet)
- `android/app/src/main/java/com/mova/sync/SyncModels.kt` — MUTABLE
- `server/src/main/java/com/mova/server/sync/registry/TableRegistry.java` — register
- `server/src/main/resources/db/migration/V20__mobile_schema_parity_v53_r46.sql` — NEW
- `Tools/WeightOracle/` — NEW oracle executable (spec-029 `RecommendationOracle` idiom)
- Test files per suite below

## Dependencies on other features

- Spec 027 (`GoalProgress`) — civil-time helpers; spec 028 (`LabMarkerStore`) — store
  idiom. Fork `WeightTracker` etc. remain follow-on (their spec comes later per
  FORGE_PORT_FEATURES).

## Cross-platform parity plan

Byte-identical: `bodyWeightEntry`/`body_weight_entry`/`body_weight_entry` DDL (column
order + dedup key), `merge`/`mergeEntries`/`displayWeight` union rules,
`summarize` trend math (EWMA constants, plausibility bounds, rate fit), `mova-weight`
source id + `weight` metric key strings.
Oracle: `Tools/WeightOracle` executable package (deps on StrandAnalytics) prints
canonical merge + summarize outputs over a fixed fixture spread; its stdout is pasted
verbatim as expected literals in a new Kotlin test — the spec-029
`RecommendationOracle`/`DailyRecommendationsSwiftOracleTest` precedent. Mirror tests
on the Swift side pin drift.

## Measurable acceptance criteria

- AC-01: GRDB `v53` + Room `46` produce byte-identical `body_weight_entry` DDL;
  UNIQUE(deviceId,takenAt,source) enforced; both migrations pinned by tests.
- AC-02: `Tools/WeightOracle` stdout matches the Kotlin oracle test literals
  byte-for-byte over the fixture spread (merge + summarize).
- AC-03: `upsertBodyWeights`→`metricSeries` projection reflects latest-per-day under
  `mova-weight`; `replaceBodyWeight` re-projects both days in one transaction
  (store tests both platforms).
- AC-04: Union per day — a manual entry shadows a Health reading for that day and is
  labeled editable; Health-only days show imported source (unit tests).
- AC-05: `displayWeight` tier order (trend → measured → profile) and >10 kg floor
  verified by tests.
- AC-06: WITHDRAWN — `setTodayWeight` was cut when the parity ledger's
  `test-only-callsite` rule found it had no production caller on either platform.
- AC-07: `body_weight_entry` present in both `SyncStreams.mutable` lists +
  `TableRegistry` + server migration; `.movabak` round-trip preserves rows.
- AC-08: Weight card renders union series + trend on all four shells; entry UI
  add/edit/delete verified (StrandTests where reachable + Android unit tests).
- AC-09: `Tools/check.sh` — all legs PASS (incl. parity-governance with the new
  twin/disposition entries and i18n audit).

## Automated testing requirements

- `swift test`: `Packages/StrandAnalytics` — `WeightSeriesTests`,
  `WeightTrendSummaryTests`, `GoalMeasureTests`, `GoalMilestonesTests` (mirror Kotlin
  literals); `Packages/WhoopStore` — `BodyWeightStoreTests`.
- Android `testFullDebugUnitTest` — `WeightSeriesTest`, `WeightTrendSummaryTest`,
  `BodyWeightStoreTest`/`DaoTest`, `WeightSeriesSwiftOracleTest` (oracle literals).
- `StrandTests` — repo facade + migration + (reachable) UI tests.
- Server — TableRegistry/migration test if the suite has the idiom; else migration
  verified by flyway validate.

## Manual validation requirements

- Simulator/emulator: log a weigh-in on each shell; chart unions with Health samples;
  edit moves a day; delete removes; trend card renders. No BLE involved.

## Definition of Done

- Implemented on `devin/031-weight-series`, merged `--no-ff` to `epic/forge-port`,
  pushed.
- Parity twins + dispositions registered; `parity_ledger` refresh clean.
- `Tools/check.sh` all legs PASS; oracle byte-identical.
- `docs/PROGRESS.md` row added; spec file list matches reality.
