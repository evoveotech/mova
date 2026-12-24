# Feature 007 implementation plan

Source audit dated 2026-12-11. The [Feature 007 spec](../specs/017-workout-tracker.md)
governs acceptance. See the [parity audit](WORKOUT_PARITY.md#feature-007-source-audit)
for existing behavior and its verification limits.

## Checkout and coordination

The audit used the shared checkout on `codex/003-metric-explanations` at
`246233b4`, including the working-tree Feature 007 spec. Features 001 and 002
are integrated on local `main` at `22cdbea7`. Feature 003 has the metric registry
and shared sheet in its branch, with screen bindings reverted and integration
pending. Feature 006 has its own checkout and can proceed independently.

After implementation authorization, create and attach
`codex/007-workout-tracker` from the current integration base under
`C:/Users/vpfeiffe/.codex/worktrees/007-workout-tracker/proactive_mova`.
Bring over the agreed 007 spec and audit changes selectively. Keep Workout child
destinations inside the existing Workout tab and coordinate any `AppRoot.kt`
or metric registry edits with 003/006. Maintain the 007 row in the shared
progress log with targeted edits. Bind statistics through the integrated
003 sheet and its metric IDs once available.

## Workout and Plans flows

- Workout lands on existing history, with **Start Workout**, **Plans** and
  **Import workout history** actions and a **Strength history** entry. Use
  the existing Add, filters, source actions, details and active-session
  presentation. Keep Start visible while unbonded with its existing Devices
  path. Plans and strength history remain available offline.
- Start Workout continues through the existing activity picker and VM-owned
  recorder. Reopen the existing session from its indicator. Render availability
  from observed state, distinguishing unselected GPS, permission denial where
  known, waiting for a fix, and captured data. For HR and external metrics,
  distinguish missing readings from measured values and identify loss only
  when the source reports it. Use the existing pause, end and discard handlers
  and confirmations. Resolve the saved summary from persisted data.
- Strength history uses Lift Log sessions and set details. Scope it to the
  existing local data/registry ownership contract, including an offline identity
  for unpaired use. Keep the existing workout projection and its analytics
  inputs intact. Where a Lift Log session has an existing paired workout row,
  link to its sets without counting it twice.
- Plans lists named plans and ordered templates. The template editor reuses the
  existing program/item shape and exercise vocabulary, with explicit accessible
  move actions for workouts and exercises. A fixed rep target uses equal range
  endpoints, and optional weight and rest remain nullable. Rename and edit act
  on the plan or template. Deletion removes the plan from use and preserves
  session snapshots and existing exercise vocabulary.
- Start a template by copying its ordered items and display name into a single
  resumable strength draft. Targets appear alongside blank actual inputs.
  Route changes and restart restore the draft, with an explicit resume or
  discard action when another template is selected. Finish confirms and commits
  one completed session and its performed sets atomically, keyed by stable draft
  ID. Clear the draft after success and reconcile a saved ID on restart.
  Discard clears the draft without inserting history. Completed-set edits use
  the session owner and template edits use the program owner. Apple-style
  carry-forward and automatic template rewrites are excluded from this flow.

## Alpha Progression import

Public examples describe semicolon-delimited workout blocks with a session
title, local start and duration, numbered exercise headings and per-exercise
set tables. The supplied German kilogram export has now been checked privately. The verified dialect and storage proposal are in the [Alpha Progression import contract](WORKOUT_ALPHA_IMPORT.md).
[Vendor export guide](https://alphaprogression.com/en/blog/alpha-progression-guide)
[Published technical example](https://alphaprogressiongarmin.utilpop.com/)

| Input to verify | Proposed destination and validation |
|---|---|
| Workout boundary, title, source ID if supplied | One Lift Log session per exported block, with a historical display name and Alpha Progression provenance. Preserve source sequence independently of newest-first UI sorting. |
| Start, offset or zone, supplied duration | Preserve the exported local time and its precision. Resolve an instant only with a known offset or a reviewable zone choice. Flag unresolved dates, DST gaps/overlaps and unknown duration. Avoid estimating missing timing. |
| Exercise heading and ordinal | Preserve the original exercise name and block order, including repeated occurrences of the same name. Preserve custom names without requiring a catalog match. Derive indices from observed order when the file establishes it. |
| Completed sets, set number, repetitions | Keep recorded set order and integer reps. Distinguish explicit zero, blank, skipped and malformed values after fixture verification. Avoid filling values from exercise targets or session averages. |
| Weight value, supplied unit and sign/qualifier | Store canonical kg where conversion is unambiguous and retain original amount, unit and load meaning for display and round trips. Flag missing units and distinguish added body weight or assistance if the verified format carries them. |
| Notes, warm-up flag, time-based sets, effort fields and unknown columns | Preserve fields with a verified semantic and storage destination. Report unsupported values during preview. Treat RIR and RPE as separate concepts until the source meaning is verified. |

Use the Android `DataSourcesScreen` OpenDocument pattern and Swift
`LiftProgramImportSheet` file importer, review and warnings pattern. Preserve
the existing Hevy/Liftosaur summary import via `LiftingImporter` and use the
Lift Log transaction for Alpha Progression set data. Reuse
generic quoting/tokenization only if it preserves block boundaries and blanks.
Use the local import layer for parsing and run work off the UI thread. Preview
issues by block and row, with counts of sessions and sets to add, duplicates
and skipped records. Block saving sessions with ambiguous identity or boundaries.
Show which records the confirmation covers.

Use verified source IDs if present. Otherwise use a versioned cross-platform
fingerprint over an unambiguous canonical encoding of the source block,
including raw date precision, ordered sets and their units, with occurrence
ordinals for identical blocks in a single export. Keep the identity independent
of filename, display settings and later manual edits. Test identical, overlapping,
reordered and edited exports. Show ambiguous overlap as a conflict for review.
At confirmation, recheck persisted identities inside the transaction, return
actual inserted/skipped counts and roll back all writes on any failure. A preview
or cancellation performs no writes.

The minimum fixture is a direct workout export from throwaway sessions, or a
faithfully sanitized excerpt containing two complete workout blocks, two exercise
headings in one block, a custom name and at least two recorded sets. Keep
separators, quoting, blank positions, column labels, date format, units and
source order. Record exporter version, platform, locale, selected separator and
weight unit. Replace personal names, dates, notes and amounts while preserving
shape. Add a second representative excerpt for each extra format claimed, such
as decimal-comma and lb. Derive malformed, duplicate, DST and unknown-field
variants from the verified fixture. No private workout records are required.

## Storage proposal for separate approval

Reuse Room `LiftEntities.kt` and Swift `LiftLogStore`. Add the Android DAO and
repository operations for sessions, sets, exercises and templates. Keep stable
row IDs and honor the existing device registry and reassignment contract.
Prefer additive plan and ordered membership tables over encoding groups in
program names or notes. Reuse existing standalone programs and expose them
through the existing Apple flow. Store source/identity and unrepresented
import details in Lift Log companion metadata keyed by stable session and
set IDs. Prove the existing unique `(deviceId, startTs, sport)` constraint
can represent the verified export before finalizing a migration. If distinct
same-second sessions are possible, propose a stable-ID relationship and an
explicit constraint migration. Never shift recorded times or overwrite a row
to fit the key. Keep imported workouts in strength history to avoid creating
activity, effort or detected-workout side effects.

Before persistence implementation, pin the approved tables, columns, indices,
constraints, source tokens, numeric representation, draft compatibility and
deletion/reassignment behavior. Add Room and GRDB migrations and update both
schema oracles and Room schema exports. Test upgrades from existing databases,
transaction failure, repeat imports, concurrent confirmation, device adoption
and preservation of old Lift Log and workout records. Both `DataBackup`
implementations package a SQLite snapshot and guard against foreign
Room/GRDB database origins. Keep new records in the database payload and test
same-platform export and restore, older backups and foreign-origin rejection.
If any settings need transfer, review both canonical settings whitelists.
Compare parser and identity output to a Swift oracle with
byte-identical expected values and reciprocal fixtures.

## Reviewable slices

1. Retained tracker. Workout landing, start accessibility, availability and
   history/detail checks through current owners. Keep the existing recorder,
   source rules, BLE commands and formulas. Validate any changed live path
   before accepting the slice.
2. Workout-history import. Verify the fixture and get approval on storage.
   Implement the pure parser and preview first, then transactional persistence,
   source labels, repeat-safe import and strength history. Reuse that history in
   the next slice.
3. Manual plans and logging. Land approved plan storage and editor, then
   template-to-draft, restore/discard and exactly-once completion. Reuse the
   strength history detail and run a combined offline journey.

## Verification by acceptance criterion

| Criterion | Planned evidence |
|---|---|
| AC-01 | Seeded Demo Compose navigation check for Workout history, named and focusable Start, and unbonded Devices affordance. Inspect both themes and large text. |
| AC-02 | Exercise Add/Edit and source-specific details/actions with seeded manual, detected, and read-only source history. Run existing editing, source-label, device-key, active indicator, clock and persistence tests. Reopen the same workout after navigation and activity recreation. |
| AC-03 | Test display mapping with absent HR and ancillary metrics, GPS not selected, denied or awaiting fix, first usable fix and reconnect. Verify accessible state text and recorded zero where valid. |
| AC-04 | Check confirmation cancel, discard, pause/resume and end, including existing empty-capture behavior. Compare displayed summary against stored fields and ensure discard adds zero rows. |
| AC-05 | On a supported physical strap, exercise changed start/presentation, reconnect, pause/resume, background/return and finish/discard paths. On a location-capable phone test permission denied/granted and accepted fixes if GPS presentation changes. Record strap model, OS, pairing and permission state, and observed data. |
| AC-06 | In offline Demo import the verified two-workout fixture with a custom exercise and multiple sets. Query saved rows and inspect strength history after restart for source, order, local time, reps and original units. |
| AC-07 | Preview mixed valid data, malformed records, unknown fields, ambiguity and duplicates. Cancel and inject a transaction failure to prove zero partial writes. Retry, race two confirmations and reimport. Include two distinct sessions with similar identity fields. |
| AC-08 | In offline Demo create Upper/Lower with Upper A and Lower A, reorder both levels, edit fixed reps and ranges, weight and rest, add custom and reused names, then relaunch. Rename and remove the plan after saving a session and check its history. |
| AC-09 | Start a template, change route and restart mid-draft, record actuals different from targets, finish and relaunch. Assert one session with actual values, preserved targets and independent edits. Repeat with discard and assert no new entry. |

Track the import and plan acceptance criteria as pending until implementation and validation. The verified German dialect has a synthetic fixture. Start with focused Windows JDK 17 tests via
`Tools/android/Test.ps1`, using `-AfterBranchSwitch` on first affected
verification. Run connected Demo checks and capture the seeded states in
`android/captures/007/`. Before merge run the full Android JVM suite, both debug
builds, and applicable Swift package and Apple app builds. Have an independent
reviewer inspect the actual diff and record evidence per criterion.
