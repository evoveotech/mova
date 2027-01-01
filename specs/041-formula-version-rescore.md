# 041 — Whole-history rescore when a scoring formula changes

> **Status:** IMPLEMENTING
> **Branch:** `devin/forge-unplanned-batch` · **Depends on:** none · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) (unplanned-features batch)

## Objective

Today a full-history re-score is wired *per fix*: #313 PART B's `runEffortRescoreIfNeeded` and
the sleep-wear-history repair each run `analyzeRecent(maxDays: historyDays)` once behind their
own ad-hoc flag. When the *next* formula changes there is no general mechanism — the stored
scores from the old formula quietly keep showing. This spec adds a durable, versioned
"formula epoch": a single integer the app stamps into settings once the whole history has been
recomputed under it. Bumping the constant is the *entire* change a formula update needs —
every install then re-scores its full history exactly once, on both platforms, through the
existing paced `analyzeRecent` machinery.

## User stories

- As a user, after an app update that changes a scoring formula, my whole history — not just
  last week — reflects the new formula, so two devices running the same version agree.
- As a user, the rescore happens in the background without me doing anything, and it does not
  stall launch or the strap sync.

## Product reference

Forge-gap feature: "whole-history rescore when a formula changes — big trust feature".
Existing precedents: `runEffortRescoreIfNeeded` (#313 PART B, Android `IntelligenceEngine`),
`sleep-wear-history-repair` (#747, Swift `IntelligenceEngine`), `RescoreBackgroundPolicy`/
`RescoreBackgroundScheduler` (#1538 pacing).

## Functional requirements

- FR-01: A pure `FormulaRescorePolicy` twin (`Packages/StrandAnalytics` + `com.mova.analytics`)
  exposes `currentFormulaVersion` (single bump-on-change integer) and
  `isRescoreOwed(appliedVersion: Int?) -> Bool` — owed when the stored stamp is absent or
  lower than current. The settings key is a named constant identical on both platforms.
- FR-02: On launch (post-warmup, off the critical path) each platform evaluates the policy;
  if owed it runs `analyzeRecent(maxDays: <full history>)` once, then stamps
  `currentFormulaVersion`. The existing one-shot repair callers keep their own flags — this
  does not replace or rename them.
- FR-03: The pass honours the existing background pacing (`RescoreBackgroundPolicy` on Apple;
  the engine's serialisation on Android). It must never delay strap sync (#1314 precedent) —
  it is triggered after, and independent of, the BLE path.
- FR-04: If the pass is killed mid-run the stamp is NOT written; the next launch retries. The
  stamp is written only by a pass that reached the end (same discipline as the rescore-owed
  watermark).
- FR-05: The decision rule is pure and identical on both platforms — oracle-tested
  byte-for-byte (stored version, current version → owed?).

## Non-functional requirements

- NFR-01: The full-history pass reuses `analyzeRecent`'s per-day cache + fingerprint skip, so
  days already scored under the current inputs are not recomputed.
- NFR-02: No schema change, no new table, no sync stream — this is a per-device stamp in
  settings/SharedPreferences, deliberately NOT synced (each device rescores its own store).

## Scope and out of scope

In scope: `Packages/StrandAnalytics` (new `FormulaRescorePolicy.swift`),
`android/app/.../analytics/FormulaRescorePolicy.kt`, the launch-time wiring in
`Strand/Data/IntelligenceEngine.swift` (or its caller `Repository`/`AppModel`) and
`android/.../analytics/IntelligenceEngine.kt` + `ui/AppViewModel.kt`. Out of scope: changing
any formula's math (the version starts at 1 with today's math as the baseline); migrating
`runEffortRescoreIfNeeded`/`sleep-wear-history-repair` onto this flag (they keep their own);
syncing the stamp; a UI surface (the pass is silent).

## Existing reusable components

- `IntelligenceEngine.analyzeRecent(maxDays:force:)` — the full-history pass already exists
  on both platforms; both one-shot predecessors call it verbatim.
- `RescoreBackgroundPolicy` / `RescoreBackgroundScheduler` — pacing + owed-mark discipline.
- Android `flagGet`/`flagSet` injection used by `runEffortRescoreIfNeeded` — same seam for
  the stamp, keeping the engine pure-JVM testable.
- Swift `historyDays` resolution used by `sleep-wear-history-repair`.

## Affected source files

- `Packages/StrandAnalytics/Sources/StrandAnalytics/FormulaRescorePolicy.swift` (new)
- `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/FormulaRescorePolicyTests.swift` (new)
- `android/app/src/main/java/com/mova/analytics/FormulaRescorePolicy.kt` (new)
- `android/app/src/test/java/com/mova/analytics/FormulaRescorePolicyTest.kt` (new)
- `Strand/Data/IntelligenceEngine.swift` (launch-time hook alongside the existing repairs)
- `android/.../analytics/IntelligenceEngine.kt`, `ui/AppViewModel.kt` (flag injection + kick)
- `Tools/RescoreOracle` or an in-test oracle for the byte-identical rule (see parity plan)

## Cross-platform parity plan

Oracle: `FormulaRescorePolicy.isRescoreOwed` over the full input space — `applied ∈ {nil, -1,
0, 1, 2, Int.max}` × `current ∈ {1, 2}` — compiled standalone from the Swift file; stdout
pasted verbatim into the Kotlin test; mirror test on the Swift side. The settings-key string
is a shared literal asserted equal in both tests.

## Measurable acceptance criteria

- AC-01: `swift test` StrandAnalytics includes `FormulaRescorePolicyTests`; Kotlin
  `FormulaRescorePolicyTest` passes with the verbatim Swift-oracle literal.
- AC-02: With stamp absent → `analyzeRecent(maxDays: historyDays)` runs once and stamps v1;
  on the next launch `isRescoreOwed` is false and no pass runs (testable via the injected
  flag on Android and an equivalent store probe on Swift).
- AC-03: A simulated mid-pass kill (stamp never written) leaves the next launch still owed.
- AC-04: `Tools/check.sh` diff legs green; no GRDB/Room/server migration is added.

## Automated testing requirements

- `Packages/StrandAnalytics` — `FormulaRescorePolicyTests` (rule + key literal).
- Android `testFullDebugUnitTest` — `FormulaRescorePolicyTest` (oracle literal + flag seam).
- `StrandTests` — stamp/owed integration test around the injected store (if reachable without
  app boot; otherwise source-level + Android-side coverage recorded honestly).

## Manual validation requirements

None hardware-bound. Record: "not exercised on device — the launch kick is verified at
source level; the pass itself is the already-shipping `analyzeRecent`."

## Definition of Done

Policy twins + oracle tests green on both platforms; launch kick wired on both; no migration;
PROGRESS.md row moved to IN REVIEW with the exact commands run.
