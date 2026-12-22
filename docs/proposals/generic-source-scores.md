# Proposal — full MOVA scores without WHOOP ("any watch feeds the engines")

> **Status: DRAFT.** Companion to [`DEVICE_SUPPORT_ROADMAP.md`](../DEVICE_SUPPORT_ROADMAP.md) (which
> records per-brand protocol facts) and [`DEVICE_DRIVER_ARCHITECTURE.md`](../DEVICE_DRIVER_ARCHITECTURE.md)
> (the `LiveHRSource` driver layer). This file specifies the *scoring* side of the same north star:
> a user with **no WHOOP** — Apple Watch, a Health-Connect-writing watch, or a file-import brand —
> should get MOVA's own Charge / Rest / Effort / activity rings computed from whatever data that
> device actually produces, degrading honestly where a signal is absent.

North star unchanged: **WHOOP is primary and must never regress.** Every phase below is additive to
the import/fold lanes; the strap path is untouched.

## 1. Objective

Today a WHOOP user sees: Charge (recovery), Rest (sleep performance), Effort (day strain), workout
strain, HRV/RHR trends, SpO₂, respiratory rate, skin temp, steps/energy. A user who imports the same
physiological signals from another watch sees only a **subset**:

| Score | WHOOP strap | Apple Watch (export.xml) | Health Connect (Android) | File import (Oura/Fitbit/Garmin/Xiaomi) |
|---|---|---|---|---|
| Daily vitals (RHR, HRV, SpO₂, resp rate, steps, kcal) | ✅ live | ✅ imported daily rows | ✅ imported daily rows | ✅ imported daily rows |
| Charge (recovery) | ✅ | ✅ `WatchRecovery` fold (SDNN+RHR vs baseline) | ✅ same fold | ✅ same fold |
| Rest (sleep performance) | ✅ | ✅ composite from stage totals | ✅ composite from stage totals | ✅ composite |
| Sleep hypnogram (staged timeline) | ✅ | ❌ **parsed, then discarded** — only stage-minute totals persist | ✅ `stagesJSON` sessions | ✅ where the export carries one |
| Skin temp deviation | ✅ | ❌ `AppleSleepingWristTemperature` is in the keep-list but dropped by the aggregator | n/a (HC has no skin temp) | ✅ where the export carries it |
| Effort (day strain) | ✅ | ❌ raw HR folded to avg/max only; `strain: nil` | ❌ `HeartRateRecord` folded to daily avg only | n/a |
| Workout strain | ✅ | ❌ imported workouts carry avg/max HR but `strain: nil` | ❌ same | n/a |
| Rings (Move/Exercise/Stand equivalents) | ✅ (activity/vitality) | ❌ `AppleExerciseTime`/`AppleStandHour`/`ActivitySummary` not in the keep-list | partial (steps/kcal land; exercise minutes don't) | partial |
| Live stream | ✅ BLE | ❌ export lane is manual; MOVAWatch is read-only display | periodic HC reads | n/a |

The gap is **coverage and fidelity, not architecture**: `WatchRecovery`, `Rest.composite`,
`DayOwnerResolver`, `MetricArbitrationPolicy` and the `-mova` computed-source fold in
`IntelligenceEngine` already score days that have no raw stream. Each phase below closes one cell of
that matrix without inventing a second scoring path.

## 2. Hard constraints (unchanged)

- **Honest capability.** A source that cannot produce a signal leaves the field `nil`; nothing is
  fabricated. Estimated scores carry honest confidence (`ScoreConfidence`, `CaptureCompleteness`)
  and provenance chips already exist in `TodayView`.
- **Offline-first.** Every lane below is on-device. No cloud, no account.
- **Parity contract.** Stored values must be byte-identical Swift ⇄ Kotlin. Parsing changes to the
  iOS-only `export.xml` lane are Swift-only by nature; anything that produces *stored scores* on both
  platforms (P5 effort-from-samples, P4 workout strain) gets a Kotlin twin in the same PR or an
  explicit callout.
- **Apple Watch data ceiling.** HealthKit exposes **SDNN HRV only** — no RMSSD, no IBI — sampled
  sparsely (a handful of readings/day + overnight). Apple Watch does **not** stream continuous HR to
  third-party apps: background sampling is ~2–5 min cadence, dense only during recorded workouts.
  Day-level Effort derived from it is an **estimate** and is labelled as such.
- **HealthKit entitlement.** Reading Apple Health natively requires
  `com.apple.developer.healthkit`, stripped when a sideloader re-signs a prebuilt IPA with a free
  Apple ID (documented in our own install docs — the reason the Shortcuts `mova_sync.txt` bridge and
  the `export.xml` lane exist). It works for build-from-source/Xcode installs.
  `healthkit.background-delivery` caps wakes at ~hourly anyway — HealthKit is a *freshness* lane,
  never a live stream.
- **Memory bound (#355).** A multi-year export holds millions of samples; `retainRawSamples:false`
  exists because holding them all jetsam-kills iOS. Any new persistence of raw samples must stream —
  batch upserts, never a retained array.

## 3. Phases (dependency order)

### P1 — Persist Apple sleep intervals as `CachedSleepSession`

`AppleHealthImporter` already produces `sleepIntervals: [SleepStageInterval]`; `AppleHealthImport`
folds them to stage-minute totals and drops the timeline. Persist them as `CachedSleepSession` rows
under `apple-health`, mirroring `WearableImporter` (which already does exactly this for Fitbit's
`levels.data`): group intervals into night sessions (contiguous blocks, main-night gate per the #375
class of fix), map stages into the canonical segment vocabulary (`deep`/`light`/`rem`/`wake`), write
`stagesJSON`. Effect: Sleep screens show a real hypnogram for watch-only nights and
`SleepMerge`'s imported-over-computed rule gains the Apple lane. **Closes a Swift/Kotlin asymmetry** —
Health Connect already writes `stagesJSON` sessions.

- Files: `Strand/Data/AppleHealthImport.swift` (+ session grouping helper in `StrandImport`), tests.
- Verify: `cd Packages/StrandImport && swift test`; fixture night → session with stagesJSON.

### P2 — Wrist temperature → `skinTempDevC`

`AppleSleepingWristTemperature` samples are parsed but have no aggregate field. Add
`wristTempDevC` to `AppleDailyAggregate`/`AppleDailySampleAccumulator`: nightly mean of the sleeping
samples minus the user's own trailing baseline (30–60 day window, mirroring how `Baselines` treats
skin temp elsewhere), written to `DailyMetric.skinTempDevC` + `metricSeries("skin_temp_dev_c")`.
This makes the temp signal a recovery input for watch-only users exactly as Oura's
`temperature_deviation` is.

- Files: `AppleHealthAggregator.swift`, `AppleHealthImport.swift`, tests.

### P3 — Rings data lane

Add `AppleExerciseTime`, `AppleStandHour` (and, where present, `AppleStandTime`) to the keep-list;
aggregate per-day `exercise_min` and `stand_hours` into `metricSeries` + `AppleDaily`. Move is already
`active_kcal`. Surfaces through the existing metric explorer/activity views — no Apple ring clone; the
data becomes available to whatever activity display the product already has. `ActivitySummary`
elements carry goal values — parse if cheap, otherwise the ring *fill* fraction is computable
client-side from stored goals.

- Files: `AppleHealthImporter.swift` (keep-list), `AppleHealthAggregator.swift`, `AppleHealthImport.swift`, tests.

### P4 — Workout strain estimate for imported workouts

Imported Apple/HC workouts carry `avgHr`/`maxHr`/`durationS` but `strain: nil`. `StrainScorer.strain`
needs a sample series; for an imported bout the honest estimate is TRIMP-class exponential weighting
from avg-HR×duration with max-HR as the cap — computed by a **pure helper in `StrandAnalytics`** with
a Kotlin oracle-twin test (per the parity contract: compile the Swift twin standalone, paste stdout
as the Kotlin expected literal). Store under `strain` on the workout row only when the estimate's
inputs are real (never fabricate from missing avgHr). UI labels it estimated.

- Files: new `StrandAnalytics/BoutStrainEstimate.swift` + `android/…/analytics` twin +
  `StrainScorer` consumers, tests both platforms.

### P5 — Persist imported HR samples → estimated day Effort

The big one. `export.xml` carries every raw `HeartRate` sample and Health Connect's
`HeartRateRecord` carries per-minute series — both currently folded to daily avg/max. Streaming-write
the samples into the store (`ppgHrSample` — the `hrSamples` UNION already exists for lower-density
HR) in bounded batches during import, then extend the existing watch-fold in `IntelligenceEngine`
(and its Kotlin twin) so a watch-only day with sufficient coverage gets a `StrainScorer` day score
graded by `CaptureCompleteness`/`ScoreConfidence`. A 2–5-min-cadence day is *not* WHOOP fidelity:
score it, label it estimated, never present it as strap-grade.

- Files: `AppleHealthImport.swift` (streaming sample writes), `HealthConnectImporter.kt`,
  `IntelligenceEngine.swift` + Kotlin twin, `CaptureCompleteness` thresholds, tests both platforms.
- Risk: import time + DB growth on multi-year exports — mitigated by chunked upserts; measure before
  merge.

### P6 — HealthKit live-read lane (freshness, entitlement-gated)

A `HealthKitSource` in `StrandiOS`/`Strand` behind `#if canImport(HealthKit)` **and** a runtime probe
(`requestAuthorization` succeeding; sideloaded re-signs fail silently and must route to the export
lane with honest UI). Foreground refresh + `HKObserverQuery`/`enableBackgroundDelivery` at `.hourly`
where the entitlement holds. Reuses the `AppleHealthImport` write path so scoring is identical to
P1–P5. Sideloaded installs keep the export lane + an **inbound** Shortcuts bridge (`Get Health
Samples` → file → MOVA), the mirror of the shipped outbound `mova_sync.txt`.

- Files: new `Strand/Data/HealthKitSource.swift` (iOS-gated), onboarding/Data Sources UI, entitlements.
- Verify: needs a **device build with a personal Apple ID** — CI cannot cover it (app-build is
  on-demand; sideload behaviour verified by hand).

### P7 — MOVAWatch return channel (spec-level, hardware-gated)

WCSession is one-directional today (phone → watch score snapshots). Add watch → phone transfer of
batched HealthKit vitals (and later `HKWorkoutSession` dense in-workout HR — already marked "M4" in
`WatchLiveHR.swift`). The closest iOS gets to a live strap without WHOOP. Requires a signed watch app
(HealthKit on watchOS has the same entitlement story) — build-from-source users only, honest fallback
otherwise.

## 4. Commands

```bash
# Pure packages (no Xcode, no strap):
cd Packages/StrandImport && swift build && swift test
cd Packages/StrandAnalytics && swift build && swift test
cd Packages/WhoopStore && swift build && swift test
# Android twins (P4/P5):
cd android && ./gradlew testFullDebugUnitTest
cd android && ./gradlew compileFullDebugKotlin
# App targets (REQUIRED — app-target Swift has no default CI):
xcodegen generate && xcodebuild -project Strand.xcodeproj -scheme Strand \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
# Diff-scoped gate before push:
Tools/check.sh
```

## 5. Testing strategy

- `StrandImport` tests: fixture `export.xml` slices → aggregates, sessions, metric keys (P1–P3).
- `StrandAnalytics` tests: bout-strain estimate oracle (P4); effort-from-sparse-samples funnel (P5).
- Kotlin oracle tests for every stored-value twin (P4, P5) — `swiftc -O` stdout pasted as expected.
- `StrandTests` for the `IntelligenceEngine` folds (P5) — run locally; CI leg is on-demand.
- Honest-data tests: missing signals stay `nil` — a watch-only day without HR never shows a strain.

## 6. Boundaries

- **Always:** `swift test`/`gradlew testFullDebugUnitTest` green before claiming a phase works;
  keep `nil`-honesty — never synthesize a signal a device didn't produce.
- **Ask first:** schema/migration changes (none expected — all targets are existing columns/tables);
  any new CI job; changing `Project.yml` target membership for the HealthKit lane.
- **Never:** touch the WHOOP BLE path; commit secrets; copy vendor code; make the account mandatory;
  fabricate continuous signals from sparse data (label estimates).

## 7. Success criteria

- A user importing a real Apple Health export sees, per day: vitals, Charge (existing),
  Rest, a **staged sleep hypnogram**, **skin-temp deviation**, **exercise/stand ring data**,
  **workout strain estimates**, and a **confidence-graded day Effort** — all under `apple-health`
  provenance, all `nil`-honest where the watch didn't measure.
- The same day set scores identically on Android via Health Connect where the signal overlaps
  (P4/P5 twins green).
- WHOOP users see zero change: strap days still win every merge.

## 8. Open questions

- Rings UI: store-only now, or a dedicated rings view? (Stored data ships either way.)
- P6 distribution: do we ship a HealthKit-capable signed build variant, or is the lane
  build-from-source-only? Affects whether P6 lands in-tree with entitlement or stays a doc.
- P5: cap DB growth by pruning imported raw samples older than N days, or keep full history?
