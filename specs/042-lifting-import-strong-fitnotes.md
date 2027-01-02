# 042 — Lifting import: Strong CSV + FitNotes CSV

> **Status:** IMPLEMENTING
> **Branch:** `devin/forge-unplanned-batch` · **Depends on:** none · **Roadmap:** [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F6 follow-on

## Objective

`LiftingImporter` already reads Hevy CSV, the Hevy Web API body, and Liftosaur JSON into the
shared "Strength Training" workout row (honest volume-load note, never a fabricated strain).
Two popular trackers are still unimportable: **Strong** (CSV export, one row per set) and
**FitNotes** (CSV export, one row per set with a unit-bearing weight column). This spec adds
both to the same importer on both platforms, through the same `LiftingSession` contract, so
the import UX, dedup, and honest labelling are unchanged.

## User stories

- As a user switching from Strong, I can import my history as strength workouts with volume
  load, without an account or network.
- As a user switching from FitNotes, same — and my lb entries are converted to kg exactly.

## Functional requirements

- FR-01: `detectFormat` distinguishes the four formats: Liftosaur (leading `{`/`[` after
  whitespace/BOM), then CSV headers — FitNotes (has a `Category` column and a
  `Weight (kg)`/`Weight (lbs)`/`Weight` column pattern) vs Strong (`Workout Name` +
  `Set Order` + `Exercise Name` columns) vs Hevy (default, existing behaviour unchanged).
- FR-02: Strong CSV: group rows into sessions by (workout name + date). `Date` is
  `yyyy-MM-dd HH:mm:ss` zoneless wall-clock → device zone via the shared
  `parseEpochSeconds`/`parseDate` (same #649 rule as Hevy). Columns: `Exercise Name`,
  `Set Order`, `Weight`, `Reps`; a set with no reps or zero reps is skipped-and-counted;
  warm-up rows are not distinguishable in Strong's export → all sets count.
- FR-03: Strong `Weight` has NO unit column. Honest rule: when a `Weight (lb)`/`Weight (lbs)`/
  `Weight (kg)`-style unit-bearing header is present it wins; otherwise the caller passes the
  user's unit assumption (`strongWeightUnit: kg|lb`, default kg — MOVA stores weightKg) and
  the import summary NOTE says which unit was assumed. lb values convert by the shared
  `LB_TO_KG`/`lbToKg` constant.
- FR-04: FitNotes CSV: one row per set: `Date` (`dd/MM/yyyy` or ISO tolerated),
  `Exercise`, `Category`, `Weight (kg)` or `Weight (lbs)`, `Reps`. Session grouping: all rows
  of one logical day merge into ONE session per day per category-group — FitNotes exports no
  workout boundary, so the day is the honest session unit. Weight column name carries the
  unit; a bare `Weight` column is kg (FitNotes' default display is kg; the assumed unit is
  named in the summary note either way).
- FR-05: Both lanes produce the existing `Session`/`LiftingSession` — volume = Σ(kg×reps),
  `topSetKg`, exercise set, skipped counts. Tolerant in the house style: malformed rows skip
  and count, never fatal; non-finite numbers rejected through `boundedReps`/`jsonDouble`.
- FR-06: No new tables, no dedup-key change — sessions land through the existing
  `upsertWorkouts`/`WorkoutRow` path under `sourceId = "lifting"` (PK is deviceId+startTs, so
  a re-import merges on the same key).

## Non-functional requirements

- NFR-01: Parsing stays pure and JVM/Swift-testable — no `Context`, no `URLSession` in the
  parsers (same discipline as the existing lanes).
- NFR-02: Input ceiling reuses `MAX_BYTES`; per-row work is O(1); grouping is a single pass.

## Scope and out of scope

In scope: `LiftingImporter.swift` + `LiftingImporter.kt` (+ shared CSV/number helpers),
import-UI unit-assumption affordance where the lifting picker already lives
(`DataSourcesView`/`DataSourcesScreen`), tests. Out of scope: Hevy API client work, Liftosaur
format changes, FIT/GPX/TCX (already covered by `ActivityFileImporter`), dedup-key redesign.

## UI wireframe

```text
Data Sources → Lifting log import
 [pick file]  →  "Looks like a Strong export."
                 Weight unit: (•) kg   ( ) lb        ← only when the header carries no unit
                 [Import]
```

## Existing reusable components

- `CsvTable`/`CSVTable`, `parseEpochSeconds`/`parseDate`, `boundedReps`, `LB_TO_KG`,
  `finish`, `groupedKg` — all already shared inside both importers.
- `ImportSummary`, `repo.upsertWorkouts`, the lifting pickers on both UIs.

## Affected source files

- `Packages/StrandImport/Sources/StrandImport/LiftingImporter.swift`
- `Packages/StrandImport/Tests/StrandImportTests/LiftingImporterTests.swift`
- `android/app/src/main/java/com/mova/ingest/LiftingImporter.kt`
- `android/app/src/test/java/com/mova/ingest/LiftingImporterTest.kt`
- `Strand/Screens/DataSourcesView.swift`, `android/.../ui/DataSourcesScreen.kt`
  (weight-unit affordance only when needed)
- `Strand/Resources/Localizable.xcstrings`, `android/app/src/main/res/values*/strings.xml`
  (the unit-assumption note — through the i18n pipeline)

## Cross-platform parity plan

Oracle: `Tools/LiftingOracle` (new tiny Swift CLI) runs `parse(data:)` over a fixture set —
a Strong CSV (kg + lb-assumed variants), a FitNotes CSV (kg + lbs headers), a malformed-rows
fixture — printing `startTs|endTs|volumeLoadKg|setCount|exerciseCount|totalReps|topSetKg|
title|skipped` per session. Stdout pasted verbatim into the Kotlin test; the mirror literals
come back into `LiftingImporterTests` so Swift cannot drift either.

## Measurable acceptance criteria

- AC-01: Same fixture file → identical session rows on both platforms (oracle-pinned).
- AC-02: A Strong export in lb lands as kg in the note's volume figure (e.g. 100 lb × 10 →
  453.59237 kg contribution); the summary names the assumed unit.
- AC-03: A FitNotes `Weight (lbs)` column converts identically; a day with two exercises
  produces ONE session.
- AC-04: Malformed rows (bad date, NaN weight, missing reps) are skipped-and-counted; Hevy
  and Liftosaur fixtures still produce their existing oracle output (no regression).

## Automated testing requirements

- `swift test` StrandImport — extended `LiftingImporterTests` incl. oracle literals.
- `testFullDebugUnitTest --tests "*LiftingImporterTest*"` — same fixtures, same outputs.

## Manual validation requirements

File-picker import on device/simulator recorded honestly in PROGRESS.md; parsing itself is
fully covered headless.

## Definition of Done

Both parsers + detection + oracle green both sides; unit-assumption UX honest; existing
formats untouched; i18n gate green; PROGRESS.md updated.
