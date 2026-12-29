# 028 — Training plans (scheduled-session thin slice)

> **Status:** IMPLEMENTING
> **Branch:** `devin/028-training-plan-slice` → merges into `epic/forge-port` · **Depends on:** 027 · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) milestone M2, detailed in [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F2

## Objective

MOVA already stores lift *templates* — `liftProgram`, `liftPlan` +
`liftPlanWorkout` (v46/v49/v50, both platforms) — but a plan is only a named
list; nothing schedules it into days and nothing reconciles "what was planned"
against "what was recorded". This spec lands the **thin slice of the fork's
plan loop** (its `plannedDay` ledger + `PlanWorkoutMatcher`/`PlannedToday`
semantics, re-expressed in MOVA's lift schema): schedule a program onto a
calendar day, see it in Workout on that day, complete/move/skip it, and read a
per-plan "planned vs done" summary — identical behaviour on Apple and Android.

## User stories

- As a user, I can schedule any saved program (optionally under a plan) onto a
  date, and that session appears in my Workout view on its day.
- As a user, the session counts as done automatically when a recorded workout
  lands on the scheduled day — whether the strap recorded it or I logged the
  lift in-app (a `liftSession` always pairs 1:1 with a `workout` row).
- As a user, I can move a session to another day, skip it, mark it done
  myself, or delete it — and history stays sensible (a moved session remembers
  the day it was first planned for).
- As a user, I can read "N of M done" per plan, on both platforms, offline.
- As a user, my scheduled sessions survive backup and app switching exactly
  like every other record.

## Product reference

Fork reference only (no shared ancestry — semantics ported, never code):
- `noop-upstream/main:Packages/StrandTraining/Sources/StrandTraining/PlannedWeek.swift`
  — the `PlannedDay` ledger shape (`day` as `yyyy-MM-dd`, status vocabulary,
  `movedFrom` = *first* planned day).
- `noop-upstream/main:Packages/StrandTraining/Sources/StrandTraining/PlannedToday.swift`
  — consume-once matching: one recorded workout completes at most one planned
  entry, in a deterministic order.
- `noop-upstream/main:Strand/AI/PlanWorkoutMatcher.swift` — ambiguity is never
  silently resolved; matching is deterministic and never declares a miss.

MOVA simplifications vs the fork (deliberate, in the slice):
- No `intent`/`family`/`zone`/`detail` columns — MOVA has no diet-plan or
  coach planner consuming them; add when a consumer lands.
- `done` is **derived on read** for strap/logged workouts (never persisted by
  a reconciler) — the `workout` table stays the sole authority, so deleting a
  workout honestly re-opens the session. Persisted `done` is reserved for the
  wearer's explicit claim (no recorded workout).
- Day-overlap only — no ±4h timed windows or sport-family matching; a
  MOVA scheduled session names the *program*, not a sport guess.

## Functional requirements

- FR-01: **Schema — identical on both stores.** Swift migration
  `v52-scheduled-sessions` (GRDB) and Room version **45** create
  `scheduledSession` with identical column order/affinities/PK/FKs:

  ```sql
  CREATE TABLE scheduledSession (
      id TEXT NOT NULL PRIMARY KEY,
      planId TEXT,
      programId TEXT NOT NULL,
      day TEXT NOT NULL,                -- 'yyyy-MM-dd' local day key
      title TEXT NOT NULL DEFAULT '',   -- program-name snapshot at schedule time
      status TEXT NOT NULL,             -- 'planned' | 'moved' | 'skipped' | 'done'
      movedFrom TEXT,                   -- day first planned for, once moved
      createdAt INTEGER NOT NULL,       -- unix seconds
      updatedAt INTEGER NOT NULL,
      FOREIGN KEY (planId) REFERENCES liftPlan (id) ON DELETE CASCADE,
      FOREIGN KEY (programId) REFERENCES liftProgram (id) ON DELETE CASCADE
  );
  CREATE INDEX idx_scheduledSession_day ON scheduledSession (day);
  CREATE INDEX idx_scheduledSession_plan ON scheduledSession (planId);
  ```

  `schema_oracle.json` gains the table with `platform: "both"` (byte-identical
  JSON in both copies).
- FR-02: **Status model (stored):** `planned` | `moved` | `skipped` | `done`.
  `isOpen = planned || moved`; `onPlan = planned || moved || done`. `skipped`
  and `done` are terminal *as stored* — revive only via a wearer action.
- FR-03: **Wearer operations** (store API, both platforms):
  `schedule(program, day, planId?, title-snapshot)` → `planned`;
  `move(id, newDay)` → `day=newDay`, `status=moved`, `movedFrom` keeps the
  *first* planned day (never overwritten on a second move);
  `skip(id)` → `skipped`; `markDone(id)` → `done` (explicit claim, no
  workout required); `resume(id)` on a skipped row → `planned`;
  `deleteScheduled(id)` removes the row. `updatedAt` stamps every write.
- FR-04: **Reconcile — pure, derived on read.** Given open scheduled rows and
  the recorded-session day keys: a recorded session whose
  `dayKey(startTs, zoneId)` equals a scheduled `day` completes **at most one**
  session — claimed by the earliest-`createdAt` open row on that day
  (tie-break `id`). Effective status = stored status, except open rows that
  claimed a workout read as `done`. A skipped row never auto-completes; a
  stored `done` never un-dones.
  **Recorded-session input, identical both platforms:** retained `workout`
  rows **∪** `liftSession` rows with `endTs IS NOT NULL`, deduped by
  `startTs`. The union is required because Android's `LiftPlanStore.finish`
  writes `liftSession`+`liftSet` only (no `workout` row), while Apple writes
  both with an identical `startTs` — the `startTs` dedup collapses Apple's
  pair and keeps Android's standalone sessions. Retained = after the same
  dismissed/dedup filters `workoutRows()`/`readSavedWorkoutHistory` already
  apply (native `liftSession` reads filter `importKey = ''`, matching
  `liftSessions(deviceId:fromTs:toTs:)`; imported Hevy/Liftosaur sessions
  arrive as `workout` rows).
- FR-05: **Overdue is presentational.** `isOverdue = isOpen && day < today` —
  rendered as a missed-past-day label; never auto-skipped, never auto-missed.
- FR-06: **Plan summary — pure.** Per `planId`: `done` count vs total
  non-deleted scheduled rows; ad-hoc rows (`planId` NULL) group under no plan.
  Rendered "N of M done" where a plan's programs were scheduled. **Verified
  gap:** `liftPlan` exists in Apple's schema (v50) but no `Strand/` code reads
  or writes it — plans are Android-only UI today, so Apple sessions are
  scheduled ad-hoc (`planId` NULL) and Apple's summary surfaces as the
  Planned section's open/done counts rather than per-plan rows. `planId`
  stays in the schema for parity and for the day Apple surfaces plans.
- FR-07: **Surfaces — Apple.** `LiftLogView` gains: a "Schedule…" context-menu
  action per program (date-picker sheet; `planId` nil — no plan UI exists);
  a **Planned** section listing scheduled sessions (overdue + next 14 days)
  with status pill and start/move/skip/mark-done/resume/delete actions.
  `WorkoutsView` gains a compact **Planned** section (overdue + next 7 days)
  so the session "appears on its day in Workout". Same component in classic
  and Neo layouts.
- FR-08: **Surfaces — Android.** `StrengthPlans` gains the same schedule
  action + date picker on programs (plan context when invoked from a plan
  page) and plan "N of M" counts; the Workout screen gains the same Planned
  section with identical states and actions.
- FR-09: **i18n** — every new string through `Localizable.xcstrings` (Apple)
  and `values*/` XML (Android), translated in **all 11 shipped locales** at
  once (the ratchet learned in 027).
- FR-10: **Backup** — `.movabak` carries `scheduledSession` with no codec
  change (full-DB dump). **Sync** — the table stays local-only in this slice,
  same as 027's goal tables; SyncStreams registration lands with the shared
  sync spec.

## Non-functional requirements

- NFR-01: `workout` rows are **never mutated** by scheduling or reconcile —
  append/read only. `liftSession`, `liftSet`, `liftPlan`, `liftProgram` writes
  unchanged.
- NFR-02: `ActiveWorkoutPersistence`, `LiveSessionView`, `LiftSessionEngine`,
  and the v49 lift import path are untouched and keep working: the v49 import
  must still populate plans/sessions after v52 lands.
- NFR-03: Day-key math uses the wearer's stored/local zone and is
  DST-correct (reuse the `goalWeek`-style day-key helper — see parity plan).
- NFR-04: Whole slice works offline, no account; nothing in the reconcile path
  touches BLE or blocks strap sync.

## Scope and out of scope

In scope: one new table + its stores, the pure reconcile/summary twins, the
two Workout/lift surfaces above, i18n, oracle + store tests.
Out of scope (explicitly, from the F2 doc): progression engines, exercise
catalogs, stall/swap detection, race pacing, MuscleMap, FTMS/trainer control,
diet intent fields, coach-plan proposals, `planInstance` as a separate table
(the slice keeps a single `scheduledSession` ledger — a plan *is* its member
rows; a separate instance table adds identity without a consumer).
Also out: per-weekday recurring routines (schedule is per-date only), and
workout-linked evidence display (which workout completed the session — the
matched row isn't persisted in the slice).

## UI wireframe

```text
LiftLogView / StrengthPlans                WorkoutsView / Workout screen
┌─────────────────────────────┐            ┌─────────────────────────────┐
│ PROGRAMS          [+ New]   │            │ PLANNED                     │
│ ┌─────────────────────────┐ │            │  Today    Pull and legs     │
│ │ Pull and legs           │ │            │           [Planned] › Move  │
│ │ 5 exercises  Start  ⋯   │ │            │  Tue 24   Upper A           │
│ │              Schedule…  │ │            │           [Moved]  from Mon │
│ └─────────────────────────┘ │            │  Mon 16   Lower B   [Missed]│
│ PLANS                       │            │ …                           │
│  Spring block — 2 of 3 done │            │ SESSIONS                    │
│  (member programs listed;   │            │  (recorded rows, unchanged) │
│   each has Schedule…)       │            │                             │
└─────────────────────────────┘            └─────────────────────────────┘
Status pills: Planned · Moved · Skipped · Done · Missed(overdue, derived)
```

## Existing reusable components

- `liftPlan`/`liftPlanWorkout`/`liftProgram`/`liftSession` schema (v46–v50,
  both platforms) and `LiftPlanStore` (Kotlin) / `LiftLogStore.swift` (GRDB).
- `Repository.workoutRows()` / Android `WorkoutDao` — deduped retained
  workout history; the same input the reconcile consumes (spec 027 reuse).
- `Goals.goalWeek`-style local-day key + zone handling (StrandAnalytics;
  Kotlin `weekAt` in `GoalProgress.kt`) — the day-key convention to mirror.
- `LiftLogView` program tiles + `start(program)`; Android `LiftPlanStore.log`
  flow — the existing "run this program" paths a scheduled row's Start reuses.
- `ScreenScaffold`/`MovaCard`/`NeoSectionTitle` (Apple), `PlanAction` and the
  dialog scaffold in `StrengthPlans.kt` (Android).

## Affected source files

New:
- `Packages/StrandAnalytics/Sources/StrandAnalytics/PlanSchedule.swift` +
  `…/Tests/StrandAnalyticsTests/PlanScheduleTests.swift`
- `Packages/WhoopStore/Sources/WhoopStore/ScheduledSessionStore.swift` +
  `…/Tests/WhoopStoreTests/ScheduledSessionStoreTests.swift`
- `android/app/src/main/java/com/mova/analytics/ScheduledPlan.kt` +
  `…/test/java/com/mova/analytics/ScheduledPlanTest.kt`
- `android/app/src/main/java/com/mova/data/ScheduledSessionStore.kt`
  (entity + DAO + store). The Planned section shipped as
  `ScheduledSessionsSection` inside `StrengthPlans.kt` (it needs the
  file-private `StrengthPlansDialog` for the Start action), not a new
  `ScheduledPlanScreen.kt`

Modified:
- `Packages/WhoopStore/Sources/WhoopStore/Database.swift` (v52 migration)
- `android/…/data/WhoopDatabase.kt` (version 45, entity + DAO registration)
- `fixtures/schema_oracle.json` **and** `android/…/fixtures/schema_oracle.json`
  (table → `"both"`, byte-identical copies)
- `Strand/Data/RepositoryPlans.swift` (new facade file — `Repository`
  extension, same split as `RepositoryGoals.swift`)
- `Strand/Screens/LiftLogView.swift`, `Strand/Screens/WorkoutsView.swift`,
  `Strand/Screens/ScheduledSessionsSection.swift` (the shared
  `PlannedSessionsSection`/`ScheduleDaySheet`/`MoveSessionSheet` component)
- `android/…/ui/StrengthPlans.kt` (schedule action + plan summaries +
  `ScheduledSessionsSection`), `android/…/ui/WorkoutsScreen.kt` (mount)
- `Strand/Resources/Localizable.xcstrings`, `android/…/res/values*/` — all
  11 locales
- `docs/PROGRESS.md` (028 row)

## Dependencies on other features

- **027 merged** — the Workout-tab Planned section and the goals stack share
  `Repository` refresh + `workoutRows`; no schema coupling.
- Sync registration deferred to the shared sync spec (027/028 tables go
  together).

## Cross-platform parity plan

- **Schema:** identical CREATE TABLE/column order/indexes in GRDB v52 and Room
  45; `schema_oracle.json` `"both"`; Room schema JSON regenerated
  (`:app:kspFullDebugKotlin` before `testFullDebugUnitTest` — the 027 flake).
- **Pure twins:** `PlanSchedule.swift` (`enum Plans` — namespaced per the
  ledger lesson from 027) ⇄ `ScheduledPlan.kt` (`object`/`file` funcs in
  `com.mova.analytics`): `dayKey`, `reconcile` (consume-once), `isOverdue`,
  `planSummary`. Every function carries the `Kotlin twin:`/`Swift twin:` doc
  claim so the parity ledger pairs them; GRDB `decode` helpers and
  Room-`@Relation`-only joins get `platform_specific` dispositions.
- **Oracle:** Swift `reconcile`/`planSummary` compiled standalone
  (`swiftc -O`) over the seeded fixture set (multi-session same-day
  ambiguity, DST-adjacent days, moved chains, skipped+workout, ad-hoc vs
  planned rows); stdout pasted verbatim as the Kotlin test's expected
  literal, plus the mirror Kotlin→Swift case list.
- **Stored values:** `scheduledSession` rows byte-identical given identical
  inputs (same id strategy = caller-supplied UUID text; same status
  vocabulary; unix seconds).
- **UI:** feature-parity, not pixel-parity — same states, actions, and
  counts on both platforms.
