# FORGE_PORT_FEATURES.md — per-feature port plans

> **Status:** DRAFT — execution detail for
> [`FORGE_PORT_ROADMAP.md`](FORGE_PORT_ROADMAP.md). The roadmap orders the
> program; this file plans each feature so implementation never disturbs
> working code. Each feature still gets its own `specs/NNN-*.md` when picked
> up — these plans are the input to those specs, not a substitute.
> **Source pinned:** `aa-phan/noop_forge` @ `3780fb2544` (`noop-upstream/main`).

## Porting mechanics — how we touch code without breaking it

### Where fork code actually lives (verified)

The fork's feature logic is in **`Packages/NoopCoreJNI/Sources/NoopCore/`** —
a Swift core shared with Android over JNI (`CoreGoals`, `CoreFood`,
`CoreWeight`, `CoreHevy`, `CoreIntervals`, …). MOVA must **not** adopt that
structure: our parity contract requires an independent Kotlin
reimplementation. Fork code is a *semantics reference* — read it with
`git show noop-upstream/main:<path>` or `git log -p noop-upstream/main --
<path>`; port the rules, not the layout.

### The fixed port order (per feature, per branch)

1. **Store schema** — GRDB migration at MOVA's next number (≥ v51; fork
   numbers are meaningless here — their v43 is `bodyWeightEntry`, ours is
   `coach-messages`) **and** the matching Room migration. Additive only.
2. **Pure logic** — `Packages/` (Swift) + `com.mova.*` (Kotlin) twins.
   Byte-identical outputs proven by oracle: compile the Swift helper
   standalone, paste stdout verbatim into the Kotlin test, plus the mirror
   test on the Swift side.
3. **Repository/data layer** — MOVA's `Repository` / `com.mova.data` seam.
4. **UI per shell** — iPhone classic → iPhone Neo (`NeoDesign.enabled` gate)
   → macOS → Android Compose → watch if in scope.
5. **Contracts** — `SyncStreams` (both `SyncModels` files + `server/`
   registry) and the `.movabak` whitelist (`BackupSettings.swift` +
   `BackupSettingsCodec`) for any new key/table.
6. **i18n** — strings through MOVA's `.xcstrings`/Android pipeline; the
   `i18n-coverage` gate applies.
7. **Gates** — `swift test` (touched packages), `compileFullDebugKotlin` +
   `testFullDebugUnitTest`, `xcodebuild` app build, `Tools/check.sh` before
   push.

### The never-break list (every spec repeats these)

- **No edits to existing migrations.** New schema is additive at the next
  version on both stores. Old backups must still restore.
- **No renumbering, no reordering** of existing tables, sync streams, or
  backup keys.
- **BLE path untouched** unless the spec names it and a physical strap
  validates it.
- **Strap sync is never delayed** by new feature work or sync streams
  (#1314 precedent).
- **Offline mode is whole** without an account; sync is additive for account
  users only.
- **Shared-file caution list** (touch only inside a spec's scope):
  `Packages/WhoopStore/…/Database.swift`, `android/…/data/WhoopDatabase.kt`,
  both `SyncModels`, both `BackupSettings` codecs,
  `schema_oracle.json`, `Localizable.xcstrings`, server stream registry,
  `RootTabView`/`RootView`/`AppRoot.kt` mounts.

---

## F1 — Goal progress clarity (pilot)

**Source:** fork `CoreGoal*.swift` + `Shared/CoachGoal*` (semantics reference
only). **MOVA today — verified:** goals are **Android-only**:
`data/GoalStore.kt`, `GoalProgress.kt`, `ui/GoalsScreen.kt`,
`notif/GoalProgressAlerts.kt`, `GoalAlertJournal.kt`. There is **no Swift
goal store** — iPhone/macOS have `HydrationStore` and `Neo/TodayPlan` only.

**Gap:** not a fork port at all — a pre-existing MOVA parity gap. The first
twin to write is ours.

**Thin slice:**
- Spec the Swift `GoalStore` mirroring the *Android* schema and counting
  rules — Android is the oracle here, not the fork.
- The one UX addition (fork-inspired): the goal row shows **which saved
  workouts counted** and which were excluded (pre-goal-creation, wrong
  activity kind, paused period).
- Surfaces: Android `GoalsScreen` (row disclosure); iPhone classic Goals
  entry under More; Neo variant via the gate; macOS sidebar page.

**Data model:** new `goal`/`goalProgress` tables on the Swift side only if
Android's existing Room schema is the contract — port its shape to GRDB,
no fork schema. `.movabak` whitelist + `SyncStreams.mutable` entries for the
new tables on both platforms in the same PR.

**Parity/oracle:** progress computation over a fixed fixture (workout before
goal creation, during, moved across week boundary, paused period) — the exact
fork edge cases, run against *our* stores.

**Regression surface:** `GoalProgressAlerts`/`GuidanceWakeup` notification
dedup; `GoalsScreen` existing flows (create/edit/pause/history); nothing
writes to health records.

**Steps:** audit Android semantics → spec → GRDB store + Swift compute →
oracle fixtures (both platforms identical results) → iPhone classic + Neo
surfaces → macOS → Android legibility row → sync/backup entries → gates.

---

## F2 — Training plans (thin slice)

**Source:** fork `Packages/StrandTraining/` (~298 files — schedule/reconcile
semantics only; the Endurance/, Measure/, catalog machinery is follow-on).
**MOVA today — verified:** lift plans already exist — v50 `liftPlan` +
`liftPlanWorkout`, plus `liftProgram`/`liftSession`/`liftSet` (v46/v49),
already in `SyncStreams.mutable`.

**Gap:** plans exist as *templates*; there is no scheduled-session →
completion reconciliation. The port content is the plan-instance + reconcile
rule, not new tables wholesale.

**Thin slice (one complete loop):**
- Schedule a program into a dated session; the session appears on its day in
  Workout.
- Complete it (recorded session links back) or move/skip it.
- "Planned vs completed" summary per plan — the fork's core loop.
- **No** progression engine, exercise catalogs, stalls/swaps, race pacing,
  MuscleMap, or FTMS in this slice.

**Surfaces:** Workout tab on both platforms (planned session row states:
scheduled/done/moved); iPhone classic + Neo; macOS. Android gets the same
rows in its Workout screen.

**Data model:** `planInstance`/`scheduledSession` tables (new migration both
stores) linking to existing `liftPlan`/`workout` ids — never duplicating
session rows. Sync + backup whitelist same PR.

**Parity/oracle:** the reconcile rule (a session counts as done when its
recorded workout overlaps the scheduled window; moves don't break history;
deletes cascade correctly) — pure helper, standalone-Swift oracle → Kotlin
literal.

**Regression surface:** `workout` table writes are append/link only — no
mutation of recorded sessions; `ActiveWorkoutPersistence` and
`LiveSessionView` flows unchanged; lift import paths (v49) must still
populate plans.

---

## F3 — Evidence-backed proactive insight

**Source:** fork "conversation ledger / voices" commit family (e.g.
`04f8499ff7`, `c9d3140aab`) — take the *evidence contract*, not the system.
**MOVA today — verified:** Android ships the deterministic engine —
`analytics/recommendation/DailyRecommendations.kt`,
`data/RecommendationSnapshot.kt`, `GuidanceEvidence.kt`, the
`GuidanceWakeup`/notification policy stack (spec 019, accepted). Apple side
has `Strand/AI/AICoach.swift` — a provider chat coach, not a rule engine.

**Gap:** the deterministic guidance surface is Android-only (same parity-gap
shape as F1).

**Thin slice:**
- Port the spec-019 rule model to Swift: versioned rules, required-input
  gates, freshness policy, rationale naming its evidence.
- One new fork-inspired behavior: the card carries a **visible evidence
  line** (which records, over what period) and withholds entirely when
  inputs are missing/stale — never a guess.
- Reuse the existing Today guidance card mount in classic + Liquid + Neo;
  Compose card already exists on Android.

**Data model:** none new — `RecommendationSnapshot`-equivalent persisted
locally only; no sync stream (recommendations are derived, not records).
If dismissal state is kept, it lands in the backup whitelist, not sync.

**Parity/oracle:** identical rule inputs → identical recommendation output +
rationale string keys on both platforms; fixture set covering missing,
stale, and sufficient data.

**Regression surface:** `AICoach` chat untouched; `DailyGuidanceAlerts` /
quiet-hours dedup unchanged on Android; Today render must not block on rule
evaluation (NFR from spec 019 stands).

---

## F4 — Weight as a measurement series

**Source:** fork `CoreWeight.swift` + their `bodyWeightEntry` migration
(v43-theirs) — and their documented lesson: HealthKit samples are mutable,
so they are **not** copied into the entry table (copying created the very
duplicates the table prevents).
**MOVA today — verified:** weight arrives as `metricSeries` "apple-health"
latest-of-day cells plus a manually-set profile `weightKg` — no own-able,
deletable series with provenance.

**Thin slice:** `bodyWeightEntry` table (manual entries: ts, kg, source) →
add/edit/delete → union read with the HealthKit series for the chart →
trend/weekly-rate readout. Provenance column records manual vs import.

**Surfaces:** Health overview weight card (classic + Neo + macOS + Android);
entry UI in the same surface, not a new tab.

**Parity/oracle:** union/dedup rule (platform records + HealthKit cells,
latest-per-source-per-day) as the pure helper.

**Regression surface:** `metricSeries` writes from HealthKitBridge stay
exactly as they are — the new table is additive; profile `weightKg` keeps
working as the manual default until migrated reads prefer the series.

---

## F5 — Food log + fasting

**Source:** fork `CoreFood*`, `CoreFasting.swift`,
`.github/workflows/food-packs.yml` (their food-database pack pipeline —
reference for sourcing, not shipping).
**MOVA today:** nothing — greenfield in our schema.

**Thin slice (spec A):** manual food entry — name, kcal, timestamp, optional
note — listed per day on a Food page. **Spec B later:** barcode/DB lookup via
a sourced food pack (licensing review first — the pack data is *not* covered
by the fork's source license). **Spec C later:** fasting timer + kcal-goal
surface.

**Data model:** `foodEntry`/`fastingWindow` tables both stores; backup
whitelist + sync streams same PR (food log follows the account).

**Parity/oracle:** day-boundary bucketing (logical day, fork's own fix —
"food and the cycle page follow the logical day") as the oracle target.

**Regression surface:** none structural — new tables only; watch that the
day-summary aggregation doesn't slow Today (query scoped to visible days).

---

## F6 — Integrations: Hevy import, Intervals.icu

**Source:** fork `CoreHevy*` (client, routines), `CoreIntervalsICU.swift`,
`Strand/Hevy`, `Strand/IntervalsICU`.
**Thin slice:** **user-initiated import only** — Hevy export → `lift_*`
tables through the existing `StrandImport`/Kotlin ingest lane; Intervals.icu
planned-workout pull into scheduled sessions (lands on F2's tables).
Two-way sync and push-out are later specs; nothing here runs without an
explicit user action.

**Regression surface:** importer dedup keys must be platform-neutral
(FNV-1a) and must not collide with WHOOP CSV import keys; lift import path
(v49 behavior) unchanged for existing sources.

---

## F7 — Shared-code fix set (maintenance track, not a spec)

Port each **only after reproducing the defect in MOVA** (or writing
"verified absent" in the roadmap audit table):

| Fix (fork commit) | Target |
|---|---|
| `@80` control word drawn as respiration | `Packages/WhoopProtocol` + Kotlin decoder |
| event-32 wear-detector decode (#87) | same |
| SQLite trigger-on-rename table rebuild | `WhoopStore` migration helper |
| cursor reads: R-R, merged HR, gravity | `WhoopStore` read paths |
| batched per-second writes | `WhoopStore` write path |
| backup pages cleared in reused memory | `Strand/Data/BackupSync` + Android export |
| strap-alarm repeat not kept → resend | BLE layer — **physical strap validation required** |
| WHOOP-4.0 placeholder ≠ heartbeat | `StrandAnalytics` HRV ingest |
| one score per wake date | `StrandAnalytics` + `AnalyticsEngine.kt` |

Each is its own `devin/fix-*` branch; bundle at most 2–3 related fixes per
PR so review stays pointed.

---

## Deferred (recorded, not lost)

| Item | Reason deferred |
|---|---|
| Race prep / endurance courses (fork `Endurance/`) | Depends on F2 + a real product decision; OpenMeteo network dependency conflicts with offline-first until designed |
| MuscleMap visualization | Needs F2's session model; pure-viz follow-on |
| Cycle tracking / stress pages | Scope decision, no audit yet |
| Journal enhancements | MOVA journal is real on both platforms — audit first whether any fork delta matters |
| Coach semantic memory + persona | Privacy review (offline embeddings) + product decision; F3 ships the deterministic 80% |
| `StrandPush`, JNI core, fork release machinery | Conflicts with MOVA architecture — permanently out (see roadmap) |
