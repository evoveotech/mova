# 027 — Goal progress clarity (Swift goal twin + counted-workout disclosure)

> **Status:** IMPLEMENTING
> **Branch:** `devin/027-goal-progress-clarity` → merges into `epic/forge-port` · **Depends on:** none · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) milestone M1, detailed in [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F1

## Objective

Workout goals shipped Android-only in Feature 008 (`workoutGoal`,
`workoutGoalTarget`, `workoutGoalInterval` — `android_only` in
`schema_oracle.json`). This spec lands the **Swift twin** — same schema, same
semantics — and adds the legibility upgrade the `noop_forge` fork inspired:
the goal row shows **which saved workouts counted** and which were excluded
(and why), on both platforms.

## User stories

- As a user, I can create, edit, pause, resume and delete a weekly workout
  goal on iPhone and macOS exactly as on Android.
- As a user, I can see which saved workouts counted toward the current week —
  and which were excluded — so the number is never a mystery.
- As a user, my goal survives switching App design (classic ⇄ Neo), backup,
  and reinstall.

## Functional requirements

- FR-01: GRDB migration `v51-workout-goals` creates `workoutGoal` /
  `workoutGoalTarget` / `workoutGoalInterval` with the **identical** column
  order, affinities, PKs and CASCADE FKs Room already creates; the schema
  oracle flips all three to `platform: "both"` (byte-identical JSON both
  copies).
- FR-02: `GoalStore` CRUD mirrors Kotlin `GoalStore.kt` operation-for-operation:
  create stamps the target at the *current* Monday-start and opens a tracking
  interval; edit stamps the new target at *next* Monday (never rewrites
  history); pause closes open intervals (`endedAt = max(startedAt, now)`);
  resume opens an interval only when none is tracking; delete cascades goal
  rows but never touches `workout` rows.
- FR-03: Pure `goalProgress` in `Packages/StrandAnalytics` mirrors Kotlin
  `GoalProgress.kt` decision-for-decision — Monday-aligned weeks in the
  **goal's stored zoneId** (DST-correct), eligibility = began in week +
  `endTs > startTs` + `endTs <= now` + began inside an open tracking
  interval; result order NoRecords → Open → Met → Partial → Missed.
- FR-04: A shared `partition` helper returns counted workouts **and**
  excluded workouts with reasons (outside week, zero duration, finished in
  the future, outside tracking interval), evaluated in the Kotlin predicate
  order, so both platforms disclose identical reasons for identical inputs.
- FR-05: Surfaces: Android `GoalsScreen` gains a counted/excluded disclosure;
  iPhone gains a Goals entry (classic under More + Neo variant via
  `NeoDesign.enabled`); macOS gains a sidebar Goals page. Same data, same
  actions, each in its own idiom.
- FR-06: Goal tables are **local-only for now** — deliberately NOT added to
  `SyncStreams` in this spec (Android's existing tables are not synced today;
  adding them requires the server `TableRegistry` + a Flyway parity migration,
  which is its own reviewable spec). `.movabak` coverage is automatic via the
  DB entry.
- FR-07: Progress reads the retained workout history after source filtering
  and duplicate selection (`Repository.workoutRows` on Apple —
  `readSavedWorkoutHistory` + `dedupCrossSource` on Android), never raw
  imports.

## Non-functional requirements

- NFR-01: Goals remain local/offline and user-controlled; no metric formulas
  change; no health records are written.
- NFR-02: `byte-identical` progress results across Swift ⇄ Kotlin for the
  fixture space in FR-03/FR-04 — proven by the mirrored tests, not by eye.
- NFR-03: Existing Android behaviour (alerts, dedup journal, ring UI) is
  untouched except the additive disclosure row.

## Scope and out of scope

In scope: `Packages/WhoopStore` (migration + `GoalStore`),
`Packages/StrandAnalytics` (`GoalProgress`), goal surfaces on all shells,
both `schema_oracle.json` copies, Kotlin `GoalProgress.kt` additive
partition helper. Out of scope: goal notifications on Apple (Android's
existing alerts stay Android-side for this spec), goal sync streams, target
types beyond weekly workout-count minimums, fork `CoreGoal*` semantics (our
contract is Android's, not the fork's).

## Existing reusable components

- `Packages/WhoopStore` actor + `syncRead`/`syncWrite` idiom (see
  `CoachMessageStore.swift`) — reuse, do not introduce a new store pattern.
- `Repository.workoutRows(days:)` for the filtered history read.
- Kotlin `GoalProgressTest` cases are the oracle fixtures — ported verbatim.

## Affected source files

- `Packages/WhoopStore/Sources/WhoopStore/GoalStore.swift` (new)
- `Packages/WhoopStore/Sources/WhoopStore/Database.swift` (`v51-workout-goals`)
- `Packages/StrandAnalytics/Sources/StrandAnalytics/GoalProgress.swift` (new)
- `Packages/WhoopStore/Tests/WhoopStoreTests/Resources/schema_oracle.json`
  and `android/app/src/test/resources/schema_oracle.json` (identical edits)
- `android/app/src/main/java/com/mova/data/GoalProgress.kt` (additive
  partition helper + test)
- Goal surfaces: `Strand/Screens/`, `StrandiOS/Neo/`, Android `GoalsScreen`
  disclosure

## Cross-platform parity plan

Direction is inverted from the usual contract: **Kotlin is the reference**
(Feature 008 shipped first). The Swift tests replay `GoalProgressTest`'s
four cases verbatim (same instants, `Europe/Berlin` zone, same expected
values) plus partition cases; a Kotlin-side test asserts the partition
helper agrees with `progress().observed` over the same fixtures — the mirror
that stops the disclosure drifting from the count.
