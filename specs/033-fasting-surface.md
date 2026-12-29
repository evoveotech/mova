# 033 — Fasting surface, thin slice (F5-B)

> **Status:** IMPLEMENTING
> **Branch:** `devin/033-fasting-surface` · **Depends on:** 032 (`fastingWindow` table + sync + backup + `FoodStore` idiom) · **Roadmap:** [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) — F5 spec B (spec 032 calls this slice "spec C")

## Objective

Port the noop_forge fasting timer's thin slice onto the `fastingWindow` table that
spec 032 already shipped: the wearer can start a fast (optionally with a target
length), watch it run, end it, answer the one question a mid-fast meal asks
("did this meal end your fast?"), see fasts that ended today/yesterday, and
delete them. No schema change, no second migration — this spec is ops + pure
logic + surfaces only. Source: `noop-upstream` `FastingTimer.swift`,
`FastingWindowStore.swift`, `FoodFastingCard.swift`, `ForgeFastingModel.swift`,
`ForgeFasting.kt`, `CoreFasting.kt`.

The fork's Android `CoreFasting.kt` is a JNI bridge into the Swift core — MOVA
does not use that architecture. Per the established pattern, this spec ships a
pure Swift twin in `Packages/StrandAnalytics` and a native Kotlin twin in
`com.mova.analytics`, pinned byte-identical by an oracle.

## User stories

- As a user, I can start a fast now — with a target length (12/14/16/18/20/24 h)
  or none — and there is only ever one clock: tapping start again shows the
  fast already running.
- As a user, I see how long the fast has run and, when a length was chosen, the
  time left (or "length reached"). I can change the length while it runs.
- As a user, stopping the fast within a minute drops it as a slip of the finger;
  a real fast is kept and listed as "Fasted 16 h 10" under the timer.
- As a user, logging a meal during a running fast asks ONCE whether the meal
  ended it: "end" closes the fast at the meal's timestamp, "keep fasting"
  continues it and is never asked again for that fast.
- As a user with a MOVA account, my fasting windows sync and back up with the
  rest of my log (already wired in spec 032).

## Product reference

- [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F5 (port order:
  schema → pure logic → repo → UI per shell → sync/backup contracts → i18n → gates).
- Fork sources (read via `git show noop-upstream/main:<path>`):
  - `Packages/StrandCore/Sources/StrandCore/Fasting/FastingTimer.swift` — the
    complete state machine: `targetHours = [12,14,16,18,20,24]`,
    `minimumSeconds = 60`, `mealSlackSeconds = 300`, `Status`/`status`,
    `durationText` ("16 h 05"), `Line`/`line`, `lastTargetMinutes`, `start`
    (one clock — returns the running fast), `setTarget`, `stop` →
    `StopOutcome` (.kept/.dropped/.none), `noteMeal` (first meal during a
    running un-asked fast sets `mealAt`, clamped to `now`; meals before
    `startTs` or after `now + mealSlackSeconds` ignored), `pendingQuestion`,
    `answer` (marks `endAsked`, clears `mealAt`; `endFast` stops at
    `min(mealAt, now)` — which itself can drop a sub-minute fast),
    `ended(now:days:)` (`endedFasts(now - max(1,days)·86400, now)`),
    `delete`.
  - `Packages/WhoopStore/Sources/WhoopStore/FastingWindowStore.swift` —
    `runningFast`, `endedFasts(from:to:)` (endTs range, newest first),
    `latestFast`, `saveFastingWindow` (INSERT OR REPLACE), `deleteFastingWindow`
    (Bool).
  - `StrandiOS/Forge/Food/FoodFastingCard.swift` +
    `ForgeFastingModel.swift` — surface shape: idle → length menu + Start;
    running → "Fasting since HH:MM", live elapsed, length menu, "Left …" /
    "Length reached", End fast; pending question row; ended lines with
    times + delete.
  - `android/.../com/noop/ui/forge/ForgeFasting.kt` — Android twin layout
    (same states, Material components).
- MOVA deltas vs fork:
  - `FastingWindow` carries `deviceId` (spec 032 schema): own windows are
    written under the constant id `mova-fasting` (the `mova-weight` /
    `mova-food` idiom), so every store op scopes `deviceId`.
  - Fork's delete path is an undo bar; MOVA uses its established
    `confirmationDialog` idiom (spec 032 Food page).
  - No Live Activity / widget, no streaks/badges/insights — thin slice only.

## Functional requirements

- FR-01 **Store ops** on the existing `fastingWindow` table (no migration):
  `WhoopStore` (GRDB) + `FoodDao`/`FoodStore` (Room) twins (the fasting queries
  join `FoodDao` — one DAO over the food-domain tables, one fake in tests):
  `runningFast(deviceId)` (endTs IS NULL, first), `endedFasts(deviceId,
  from, to)` (endTs NOT NULL in [from,to], newest first), `latestFast(deviceId)`
  (newest by startTs), `saveFastingWindow` (INSERT OR REPLACE),
  `deleteFastingWindow(id)` → Bool. Constant `fastingDeviceId =
  "mova-fasting"` (Swift `WhoopStore.fastingDeviceId` ↔ Kotlin
  `FoodDao.FASTING_DEVICE_ID` — note `FoodDao`, not a separate `FastingDao`).
- FR-02 **Pure twins** `FastingTimer` in `Packages/StrandAnalytics` +
  `com.mova.analytics` — database-free, mirroring the spec-032 `FoodLog`
  split. Both operate on a pure `Fast` mirror struct (id, startTs, endTs,
  targetMinutes, mealAt, endAsked — the analytics layer cannot see
  WhoopStore/Room types; converters live in the store layer per the
  `asLogEntry`/`asFoodEntry` precedent):
  - constants `targetHours`, `minimumSeconds`, `mealSlackSeconds`;
  - `Status` + `status(_ fast:, now:)` (elapsed clamped ≥0; targetEnd/
    remaining/targetReached only with a length; `elapsedText`,
    `remainingText` nil without a length or once reached);
  - `durationText(seconds:)` — "H h MM", minutes zero-padded, negatives →
    "0 h 00";
  - `Line` + `line(_ fast:)` — nil while running;
  - `newFast(id:, deviceId:, now:, targetMinutes:)` — non-positive target →
    nil;
  - `stopping(_ fast:, at:)` → `StopOutcome` (`.kept` copy with
    `endTs = max(at, startTs)`, `mealAt` cleared / `.dropped` when
    `end - startTs < minimumSeconds`; `.none` is decided store-side);
  - `notingMeal(_ fast:, loggedAt:, now:)` → Fast? — first loggedAt in
    `[startTs, now + mealSlackSeconds]` → copy with `mealAt = min(first, now)`;
    nil when `endAsked`, `mealAt` already set, or no meal during;
  - `asksToEnd(_ fast:)` — running && `!endAsked` && `mealAt != nil`;
  - `answering(_ fast:, endFast:, now:)` → `Answer(updated: Fast,
    stopAt: Int?)` — `endAsked = true`, `mealAt` cleared; `stopAt =
    min(mealAt ?? now, now)` only when `endFast` (the store layer then
    applies `stopping`, so a sub-minute fast can still drop);
  - `endedRange(now:, days:)` → (from: Int, to: Int) —
    `now - max(1, days)·86400` to `now`.
- FR-03 **Store + facade orchestration** (the thin DB-coupled layer over
  FR-02): `WhoopStore`/`FoodStore` twin ops `startFast(now:targetMinutes:)`
  (returns running fast if any — one clock), `setFastTarget(minutes:)`,
  `stopFast(at:)` → `StopOutcome`, `noteMealIfFasting(loggedAt:now:)`,
  `pendingFastQuestion()`, `answerFast(endFast:now:)` → `StopOutcome`,
  `endedFastLines(now:days:)` → `[Line]`, `lastFastTargetMinutes()`,
  `deleteFast(id:)` → Bool. Facade pass-throughs on `Repository`
  (Strand/Data) + `WhoopRepository` for the UI.
- FR-04 **`noteMeal` hook.** After every successful `saveFoodEntries`
  (facade `logFood` + `updateFood`, both platforms — mirroring the fork's
  `FoodLog.save` wrapper): `noteMealIfFasting(loggedAt: <saved ats>,
  now: now)` — never on failed saves.
- FR-05 **Surfaces.** A Fasting card at the top of the Food page, all
  shells — same file layout as spec 032 (shared
  `Strand/Screens/FoodView.swift` covers macOS + iOS-classic + iOS-Neo;
  `com.mova.ui.FoodScreen` on Android):
  - idle: "Fasting timer" label, length menu (No set length /
    12/14/16/18/20/24 h, preselected to the last used target), Start;
  - running: "Fasting since HH:MM", live ticking elapsed
    (`Text(timerInterval:)` on Apple; `LaunchedEffect` + 1 s tick on
    Android), length menu that updates the running fast's target,
    "Left 4 h 00" / "Length reached", End fast;
  - pending question: "Did this meal end your fast?" with [End fast] /
    [Keep fasting];
  - ended lines (today + yesterday): "Fasted 16 h 10", start–end times,
    delete via `confirmationDialog`.
  Design tokens only (`MovaCard`, `MovaFont`/`MovaColor`,
  `Palette`/`Metrics` on Android). All strings localized.
- FR-06 **i18n.** Every new literal in `Localizable.xcstrings` (12 locales)
  + `strings.xml` (10 locales), per the spec-031/032 authoring idiom.
- FR-07 **Parity ledger.** Doc-claim twins on all new public APIs both
  sides; new `add-unpaired-*`/`test-only-callsite` findings resolved per
  the established rules (claims, real callers, or dispositions);
  `--refresh-derived` accepted.

## Acceptance criteria

- AC-01: `Tools/FastingOracle` emits `status`/`durationText`/`line`/
  `newFast`/`stopping`/`notingMeal`/`answering`/`endedRange` over the
  fixture spread; Kotlin `FastingSwiftOracleTest` asserts the output
  verbatim; Swift `FastingTimerTests` (StrandAnalyticsTests) pins the same
  fixtures — byte-identical.
- AC-02: Starting while a fast runs returns the running fast unchanged —
  one clock only (store tests both sides).
- AC-03: Stop at +30 s → `.dropped`, row deleted, no line; stop at 16 h
  10 m → `.kept`, line reads "16 h 10" (store tests).
- AC-04: Meal before `startTs` asks nothing; meal during asks once
  (`pendingFastQuestion` non-nil, `mealAt` = earliest meal); "end" →
  `endTs = mealAt`; "keep" → `endAsked`, running continues, a second meal
  does not re-ask (store + oracle tests).
- AC-05: After `setFastTarget(18 h)`, `lastFastTargetMinutes` = 1080 and
  the next idle card preselects 18 h.
- AC-06: `endedFastLines(days: 2)` lists today's/yesterday's ended fasts
  newest-first; `deleteFast` removes the row and the line.
- AC-07: The card compiles and renders on all four shells; every literal
  localized; parity ledger 0 new findings after dispositions;
  `Tools/check.sh` all legs green.

## Scope and out of scope

In scope: store ops + pure `FastingTimer` twins + orchestration, the
`noteMeal` hook, the Food-page Fasting card on all shells, i18n, tests,
parity ledger.
Out of scope: Live Activity / widgets / watch surfaces
(`StrandiOSWidgets/FastingLiveActivity*` stay on the fork), notification
scheduling for target-reached, streaks/badges/phases/insights, coach
integration, multi-day fasting history beyond the today+yesterday lines,
editing an ended fast, Health write-back, fork-specific Forge chrome
(`ForgeChip`, `GoalHeroImage`, undo queue — MOVA idioms substitute).

## UI wireframe

```text
Food page — Fasting card (top of page, all shells)
┌─────────────────────────────────────┐
│ idle                                │
│  ⏱ Fasting timer        [Start ▶]   │
│    Length: (menu: — / 12–24 h)      │
├─────────────────────────────────────┤
│ running                             │
│  ⏱ Fasting since 20:15  [End ■]     │
│    16 h 05  (ticking)               │
│    Length: 18 h   Left 1 h 55       │
├─────────────────────────────────────┤
│ pending question (meal logged)      │
│  Did this meal end your fast?       │
│        [ End fast ]  [ Keep ]       │
├─────────────────────────────────────┤
│ ended (today + yesterday)           │
│  Fasted 16 h 10   20:15 – 12:25  🗑 │
│  Fasted 14 h 02   19:40 – 09:42  🗑 │
└─────────────────────────────────────┘
```

## Test plan (by AC)

- `Tools/FastingOracle` + `FastingSwiftOracleTest` (Kotlin) +
  `FastingTimerTests` (Swift mirror) — AC-01.
- `FoodStoreTests` (WhoopStore) + `FoodStoreTest` (Kotlin) additions:
  one-clock, setTarget, stop kept/dropped boundary at 60 s, noteMeal
  window rules + slack clamp, answer end/keep paths, ended range, delete,
  lastTarget — AC-02–06.
- Facade hook test: `logFood` during a running fast → pending question
  (Kotlin `FoodStoreTest`; Swift StrandTests) — AC-04.
- Parity-ledger `--no-baseline` scan → claims/dispositions →
  `--refresh-derived`; `Tools/i18n_audit.py --ci`; `Tools/check.sh` —
  AC-07.
