# 029 — Daily guidance on Apple (spec-019 engine port)

> **Status:** IMPLEMENTING
> **Branch:** `devin/029-daily-recommendations` → merges into `epic/forge-port` · **Depends on:** 027, 028 · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) milestone M3, detailed in [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F3

## Objective

Android ships the deterministic guidance engine (spec 019, accepted):
`DailyRecommendations` (versioned rules), `RecommendationSnapshot`
(device-private evidence store), `GuidanceEvidence` (source filter + intact-session
verification), and the `DailyGuidanceCard` on Today. **Apple has none of it** —
its only guidance surface is `AICoach`, a provider chat, not the rule engine.
Same parity-gap shape as F1: the Android implementation is the oracle and this
spec lands the Swift twin stack, end to end.

## User stories

- As a user on macOS or iOS, the Today screen shows the same daily guidance
  card Android shows — action, evidence with its dates, limitation, one detail
  link — when my imported WHOOP evidence supports it.
- As a user, the card withholds entirely when evidence is missing, stale, or
  ambiguous — never a guess.
- As a user, the card's evidence line names which records it used and over
  what period (the fork's evidence-contract addition).
- As a user, my evidence survives relaunch and is verified against the stored
  sessions it claims — editing or deleting a session invalidates the night's
  evidence.

## Product reference

- **Oracle:** `android/…/analytics/recommendation/DailyRecommendations.kt`,
  `data/RecommendationSnapshot.kt`, `data/GuidanceEvidence.kt`,
  `ingest/RecommendationImportEvidence.kt`, `ui/DailyGuidanceCard.kt`,
  and the accepted rule contract in [`specs/019-daily-recommendations.md`](019-daily-recommendations.md).
- Fork inspiration (UX only): the "conversation ledger / voices" family's
  evidence contract — a visible evidence line naming the records and period —
  which spec 019's card already expresses.

## Functional requirements

- FR-01: **Swift evaluator twin — `StrandAnalytics/DailyRecommendations.swift`.**
  `enum DailyRecommendations` with `VERSION = 1`, `Night` (sourceId, wakeDay,
  startedAt, endedAt, asleepMinutes, needMinutes, hrv, restingHr — Int start/end
  unix seconds, `yyyy-MM-dd` wakeDay), `Result` (`insufficient`, `noMatch`,
  `sleepOpportunity(Night)`, `activityCheckIn(night:baselineStart:baselineEnd:hrv:restingHr:)`),
  and `evaluate(asOf:zone:guidanceDay:observations:)` byte-identical to the
  Kotlin: usable-night filtering (start < end ≤ asOf, endedAt's zoned day ==
  wakeDay), single-unambiguous-current join, strict asleep < need rounding
  comparison (roundToInt both sides, equality = no-match), 30-day same-source
  baseline (single night per day), `ReadinessEngine.evaluate` fed only
  ln-domain-gated hrv + range-gated restingHr, both signals must exist and both
  must be WATCH/BAD for `activityCheckIn`, otherwise `noMatch` when sleep was
  resolved or `insufficient` when it was not.
- FR-02: **Import evidence join — `StrandImport/RecommendationImportEvidence.swift`.**
  `recommendationNights(cycles:sleeps:sourceId:)` byte-parity with the Kotlin:
  non-nap sleeps grouped by (cycleStart, wake) with agree-on-identity join;
  per-day single-cycle resolution; `cycle_timezone` offset semantics identical
  (`OffsetDateTime` parse → `LocalDateTime`+offset fallback →
  `withOffsetSameInstant`). Adds a `StrandImport → StrandAnalytics` dependency
  edge mirroring Kotlin's `ingest → analytics` (documented in `Package.swift`).
- FR-03: **Device-private snapshot — `Strand/Data/RecommendationSnapshot.swift`.**
  Atomic JSON file (`daily-recommendation-evidence.json`) outside iCloud/iTunes
  backup, `format = 1`, `MAX_NIGHTS = 31` (newest by wakeDay), revision
  counter, `replace`/`clear`/`read`/`document`/`withMutation` semantics with
  `expectedRevision` guards — mirroring the Kotlin members. `acceptedAt` is
  persisted; `dailyDeliveryAllowed` is written `false` because the
  notification leg (`DailyGuidanceAlerts`) is out of this slice (see OOS-01).
- FR-04: **Session verification — `Strand/Data/GuidanceEvidence.swift`.**
  `intactGuidanceNights(nights:sessions:)` twin (stored row must share
  startTs, deviceId, endTs; not `userEdited`; no `startTsAdjusted`) plus the
  source filter (`importedSourceIds` semantics: canonical `"my-whoop"` alone,
  else active strap + canonical). The read path needs one new WhoopStore
  query: `recommendationSessions(deviceId:from:to:)` twin of the Room DAO
  (SELECT * FROM sleepSession WHERE deviceId=? AND startTs BETWEEN ? AND ?).
- FR-05: **Importer wiring.** `WhoopImporter.importExport` computes evidence
  nights when `deviceId == "my-whoop"`, export untruncated, and both cycle and
  sleep tables are present; `clear` (guarded) when the import *replaces*
  evidence (deviceId == my-whoop AND either table present) and `replace`
  (guarded) after upserts when evidence is non-empty — the same
  clear-then-replace order and `expectedRevision` guards as
  `WhoopCsvImporter.importExport`.
- FR-06: **Today card — `Strand/Screens/DailyGuidanceCard.swift` + mount.**
  SwiftUI twin of `DailyGuidanceCard`: evaluated for the current logical day
  only (`Repository.logicalDayKey`), re-evaluated on evidence change and on a
  minute tick (no per-frame work; evaluation off the render path per
  NFR-03). States identical to Android: actionable result → `InsightCard`-style
  card + detail link button; `insufficient` with source evidence → nothing
  (Android renders the insufficient text only in the notification-focus
  variant, which is out of scope — see OOS-01); `noMatch` → omitted; non-current
  day → omitted. Mounts in classic `TodayView`, `LiquidTodayView` (both platform
  branches), and the Neo `todaySections` flow at Android's `guidanceAndActions`
  position — after the recovery-vitals section, falling back to after the hero
  when vitals are hidden.
- FR-07: **i18n.** The `daily_guidance_*` strings (+ `guidance_notifications_no_match`
  and the detail template) ported into `Strand/Resources/Localizable.xcstrings`
  as 11 keys for all 12 locales, reusing the Android `values-*/` translations
  where shipped and matching-authored ones for nl/th/zh-Hant; format arguments
  kept positional-identical. Android `DailyGuidanceCard` untouched.

## Non-functional requirements

- NFR-01: Same inputs + VERSION → byte-identical result enum + evidence
  payload on both platforms (oracle test).
- NFR-02: Everything on-device; snapshot is device-private (excluded from
  backup, never synced — derived evidence rebuildable by re-import).
- NFR-03: Rule evaluation must not delay Today rendering (evaluate off the
  render path, like Android's `Dispatchers.Default`).
- NFR-04: No writes to `sleepSession`/any synced table; the snapshot file is
  the only new persisted state. `AICoach` untouched.

## Out of scope

- OOS-01: **Notification delivery.** `DailyGuidanceAlerts`, quiet hours,
  `dailyDeliveryAllowed`, `guidanceFocus` deep-link — Android-only for now.
  A later spec ports the delivery policy; the snapshot schema already carries
  the field so no migration is needed then.
- OOS-02: Dismissal state (spec 019 deferred it too).
- OOS-03: Additional rules beyond `sleep-opportunity/1` and
  `activity-check-in/1` (load-based actions deferred per spec 019's input
  audit).
- OOS-04: `.movabak` / sync coverage — device-private derived state by design
  (features doc F3: "no sync stream").

## Affected source files

New: `Packages/StrandAnalytics/Sources/StrandAnalytics/DailyRecommendations.swift`,
`Packages/StrandAnalytics/Tests/StrandAnalyticsTests/DailyRecommendationsTests.swift`,
`Packages/StrandImport/Sources/StrandImport/RecommendationImportEvidence.swift`,
`Packages/StrandImport/Tests/StrandImportTests/RecommendationImportEvidenceTests.swift`,
`Strand/Data/RecommendationSnapshot.swift`, `Strand/Data/GuidanceEvidence.swift`,
`Strand/Screens/DailyGuidanceCard.swift`,
`Packages/WhoopStore/Tests/WhoopStoreTests/RecommendationSessionStoreTests.swift`,
`StrandTests/RecommendationSnapshotTests.swift`, `StrandTests/GuidanceEvidenceTests.swift`,
`Tools/RecommendationOracle/` (the AC-02 oracle generator, `swift run`),
`android/…/analytics/recommendation/DailyRecommendationsSwiftOracleTest.kt`
(Swift-stdout oracle literal).
Modified: `Packages/StrandImport/Package.swift` (StrandAnalytics dep),
`Packages/StrandImport/Sources/StrandImport/ImportCoordinator.swift` + `ImportModels.swift`
(deviceId + evidence fields on `WhoopImportResult`),
`Packages/StrandImport/Sources/StrandImport/WhoopExportImporter.swift`
(truncation flag + evidence computation),
`Packages/WhoopStore/Sources/WhoopStore/MetricsCache.swift` (`recommendationSessions`),
`Strand/Collect/StorePaths.swift` (snapshot path),
`Strand/Data/WhoopImporter.swift` (`withMutation` + clear→upsert→replace wiring),
`Strand/Data/GuidanceEvidence.swift` (`Repository.guidanceEvidence` facade; the
`importedSourceIds` role is already played by `Repository.importedReadIds`),
`Strand/Screens/TodayView.swift`, `Strand/Liquid/LiquidTodayView.swift`
(mounts — classic, liquid, and the Neo `todaySections` flow),
`Strand/Resources/Localizable.xcstrings`,
`Tools/parity_dispositions.json`, `docs/PROGRESS.md`.
Android: `DailyRecommendationsSwiftOracleTest.kt` only (the Kotlin stack already ships).

## Dependencies on other features

027 (goals — none; disjoint), 028 (scheduled sessions — none). The evaluator
reuses `ReadinessEngine` + `Baselines` (already twins). Evidence depends on the
WHOOP CSV import path existing on Apple (`WhoopExportImporter` — verified
present, parses `sleep_need_min`).

## Acceptance criteria

- AC-01: `DailyRecommendationsTests` mirrors the five Kotlin cases
  (`sleepWinsOverEligibleActivityAndIsDeterministic`,
  `activityUsesSameSourcePersonalBaseline`,
  `missingStaleFutureAndConflictingCyclesAreUnavailable`,
  `opposingVitalsAndEqualDisplayedSleepResolveWithoutGuidance`,
  `impossibleAsleepDurationAndVitalsAreUnavailable`) and passes.
- AC-02: Oracle — the Swift evaluator is compiled standalone over a fixture
  spread and its stdout is pasted verbatim as expected literals in a Kotlin
  test (parity contract), plus the Kotlin suite keeps passing unchanged.
- AC-03: `recommendationNights` tests cover: cycle+sleep join by identity,
  conflicting same-day cycles rejected, `cycle_timezone` offset handling,
  missing need → night emitted with nil need, nap rows excluded.
- AC-04: Snapshot tests: round-trip persistence, MAX_NIGHTS trim keeps newest,
  revision guard rejects stale writes, clear→replace ordering, format≠1 →
  empty document.
- AC-05: `intactGuidanceNights` drops nights whose session was edited, deleted,
  onset-adjusted, or attributed to another device.
- AC-06: Both app targets build; the card renders on Today (classic + Liquid +
  Neo) under each state; `Tools/check.sh` all legs green.
- AC-07: i18n audit green — all new keys translated in every catalog locale.

## Test plan

`swift test` on StrandAnalytics + StrandImport + WhoopStore; xcodebuild Strand
+ MOVAiOS; `testFullDebugUnitTest` (Kotlin oracle + regression);
`Tools/check.sh`. Manual: import a WHOOP export on macOS → card appears;
edit the session → card withholds.

## Definition of Done

Engine, evidence chain, and card live on both platforms with byte-identical
outputs on identical inputs; gates green; merged into `epic/forge-port`.
