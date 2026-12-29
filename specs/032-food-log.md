# 032 — Food log, thin slice (manual entry + logical-day list)

> **Status:** IMPLEMENTING
> **Branch:** `devin/032-food-log` · **Depends on:** 031 (store idiom, oracle recipe) · **Roadmap:** [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) — F5 spec A

## Objective

Port the noop_forge food log's thin slice: the wearer can record what they ate — a
name, calories, when, an optional note — and see it listed per LOGICAL day (the
04:00 rollover, `LogicalDay`), grouped into meals. This is spec A of F5: manual
entry only. Barcode/food-pack lookup (spec B) and the fasting timer (spec C) are
explicitly later. Source: `noop-upstream` `FoodLog.swift`, `FoodLogStore.swift`,
`FastingWindowStore.swift`, `LogicalDay.swift`, `CoreFood.swift`.

MOVA's table is leaner than the fork's `foodLogEntry` on purpose — the fork's
catalogue-snapshot columns (`per100g`/`foodId`/`photoId`/`portionId`/`recipeId`/
`estimatedKeys`/`brand`/`grams`/`portionLabel`/`healthId`) belong to spec-B/C
surfaces and are not carried now; adding them later is a normal additive migration.

## User stories

- As a user, I can log "about 600 kcal at the canteen" — name + kcal + when —
  with an optional note, edit it, and delete it.
- As a user, a snack logged at 00:30 counts to the evening it ends (logical day,
  04:00 rollover), not the next calendar day.
- As a user, the day's entries group into meals: my picked meal wins, otherwise
  entries within 45 minutes of each other are one meal.
- As a user, I see the day's kcal total; the same total is banked into
  `metricSeries` (`calories_in`) so the nutrition readouts agree.
- As a user with a MOVA account, my food log syncs to the hosted backend and
  follows me across devices.

## Product reference

- [`docs/FORGE_PORT_FEATURES.md`](../docs/FORGE_PORT_FEATURES.md) F5 (port order:
  schema → pure logic → repo → UI per shell → sync/backup contracts → i18n → gates).
- Fork sources (read via `git show noop-upstream/main:<path>`):
  - `Packages/StrandCore/Sources/StrandCore/LogicalDay.swift` — the ONE day
    boundary: rollover 04:00, noon-anchored date, wall-clock boundary semantics,
    `days(endingAt:count:)`, `moment(onDay:timeOf:)`.
  - `Packages/StrandCore/Sources/StrandCore/Food/FoodLog.swift` — `MealKind`
    (around-time bounds, picked-vs-grouped), `meals()` 45-minute grouping,
    `quickEntry`, `edited`, `day(of:)`.
  - `Packages/WhoopStore/Sources/WhoopStore/FoodLogStore.swift` — table DDL,
    `saveFoodLogEntries` (upsert + same-transaction day re-bank), ordered reads,
    `isValid` guards, `rebankFoodLogDay` (macros banked only when known, kcal
    always — even 0 for a logged day).
  - `Packages/WhoopStore/Sources/WhoopStore/FastingWindowStore.swift` —
    `fastingWindow` row (schema only this spec).
  - `Packages/NoopCoreJNI/Sources/NoopCore/CoreFood.swift` — op surface
    (`food.quick`, `food.edit`, `food.delete`, `food.day`).

## Functional requirements

- FR-01 **Schema (GRDB `v54-food-log` / Room `47`).** Two tables, additive only:
  - `foodEntry` (Swift) / `food_entry` (server): `id TEXT PK`,
    `deviceId TEXT NOT NULL` (`mova-food` for own entries, as `mova-weight`),
    `loggedAt INTEGER NOT NULL` (epoch **seconds**), `day TEXT NOT NULL`
    (yyyy-MM-dd LOGICAL day), `meal TEXT NULL` (breakfast/lunch/dinner/snack —
    NULL groups by time), `name TEXT NOT NULL`, `kcal REAL NOT NULL`,
    `proteinG REAL NULL`, `carbsG REAL NULL`, `fatG REAL NULL`,
    `note TEXT NULL`, `origin TEXT NOT NULL` (`manual`/`quick`/`imported` —
    raw string, extensible), `createdAt INTEGER NOT NULL`,
    `updatedAt INTEGER NOT NULL`.
    UNIQUE index `(deviceId, loggedAt, name, kcal)` (idempotent re-log/sync)
    + index `(deviceId, day, loggedAt)` (per-day reads in eating order).
  - `fastingWindow` (Swift) / `fasting_window` (server): `id TEXT PK`,
    `deviceId TEXT NOT NULL`, `startTs INTEGER NOT NULL`, `endTs INTEGER NULL`,
    `targetMinutes INTEGER NULL`, `mealAt INTEGER NULL`,
    `endAsked INTEGER NOT NULL DEFAULT 0`, `createdTs INTEGER NOT NULL`.
    Index `(deviceId, startTs)`. Schema only — spec C adds the timer ops.
- FR-02 **Row + store ops.** `FoodEntry` (Swift, `Row`-decode idiom from
  `BodyWeightRow`) / `FoodEntry` + `FoodDao` (Kotlin). Ops on `WhoopStore` /
  `WhoopDatabase`:
  `saveFoodEntries` (INSERT OR REPLACE, all-or-nothing, `isValid` guard:
  name non-blank after trim, kcal finite ≥0 <50000, macros finite ≥0 when
  present, day key length 10 — then re-bank every touched day in the same
  transaction, including days entries moved AWAY from on edit),
  `foodEntries(deviceId, from, to)` (ORDER BY loggedAt, createdAt, id),
  `foodEntry(id)`, `deleteFoodEntries(ids)` (returns removed rows + re-banks
  their days in one transaction).
  `day` is banked at write time via `LogicalDay.key(loggedAt)` — callers pass
  the instant, never the day.
- FR-03 **metricSeries re-bank.** `rebankFoodDay`: delete the day's rows for the
  four keys under source id `food-log`, re-insert summed
  `calories_in`/`protein_g`/`carbs_g`/`fat_g`. `calories_in` always banks
  (a logged day of 0 kcal is a real zero); macros bank only when some entry that
  day knew them — unknown stays unknown.
- FR-04 **Pure twins.** `Packages/StrandAnalytics` + `com.mova.analytics`:
  - `LogicalDay` — `rolloverHour = 4`; `date(at, rolloverHour, zone)` (wall-clock
    boundary, noon-anchored — subtracting seconds would break on DST);
    `key(at)` → `yyyy-MM-dd`; `days(endingAt:count:)`; `moment(onDay:timeOf:)`
    (a picked clock-time before 04:00 belongs to the calendar date AFTER the
    day key); `date(forDay:)`-style day-key→noon parse for the page.
  - `FoodLog` — `MealKind` enum + `around(hour, minute)` bounds
    (04:00–10:29 breakfast, 11:00–14:59 lunch, 17:00–21:59 dinner, else snack);
    `meals(entries)` (picked meal equal to previous picks together, else a
    ≤45-minute gap to the previous entry groups by time); `quickEntry`-style
    builder + `edited` (re-stamps day when `at` moves; bumps `updatedAt`).
  - `FoodDay` — per-day summary: entries, meals, summed kcal (+macros when
    known).
- FR-05 **Repository facade.** `Repository` (Strand/Data) + `WhoopRepository`
  twins: `foodEntries(day)`/`foodDay(day)` (entries + meals + totals),
  `logFood(name, kcal, at, meal, macros, note)` (returns nil on `isValid`
  rejection), `updateFood(id, …)`, `deleteFood(id)`.
- FR-06 **Surfaces.** A Food page on each shell: logical-day picker (with
  prev/next + today), day total header, meal-grouped entry list
  (name, kcal, time, note), add/edit sheet (name, kcal, optional macros,
  date+time, note), delete with confirmation:
  - macOS + iOS-classic `Strand/Screens/FoodView.swift` — new `NavItem.food`
    in the **Body** sidebar group.
  - iOS Neo `StrandiOS/Neo/FoodPage.swift` — same page per the Neo idiom.
  - Android `com.mova.ui.FoodScreen` + `FoodSheet` (editor mirroring
    `WeightSheet`'s pattern) — routed like `WeightSheet` (HealthOverview /
    its nav surface).
- FR-07 **Sync contract.** `food_entry` + `fasting_window` in both
  `SyncStreams.mutable` lists, `TableRegistry`, server Flyway `V21`
  (`V21__mobile_schema_parity_v54_r47.sql`) with RLS + index parity per the
  V20 precedent.
- FR-08 **Backup.** Tables travel in the whole-DB `.movabak` copy
  automatically (spec-031 finding); assert via a `BackupSyncRoundTripTests`
  extension + Android `holdsData` classification — `foodEntry` is user content.
- FR-09 **i18n.** New UI strings on both platforms (Food page title, meal
  labels, editor fields, delete confirm) — `Localizable.xcstrings` × 12
  locales + `android/app/src/main/res/values-*/strings.xml` × 10.

## Cross-platform parity plan

Byte-identical: `food_entry`/`fasting_window` DDL (column order + unique key),
`LogicalDay` rollover semantics (04:00 wall-clock boundary, noon anchor, DST),
`MealKind.around` bounds, `meals()` grouping rule (picked-equal ∨ ≤45 min gap),
`isValid` bounds, re-bank sums (`calories_in` always; macros only when known),
`mova-food` + `food-log` source-id strings.
Oracle: `Tools/FoodOracle` executable package prints `LogicalDay.key`/
`days`/`moment`/`MealKind.around`/`meals` groupings over a fixed fixture spread
(including a DST window) — stdout pasted verbatim as Kotlin test literals
(spec-029 `RecommendationOracle`, spec-031 `WeightOracle` precedent). Mirror
Swift tests pin drift.

## Measurable acceptance criteria

- AC-01: GRDB `v54` + Room `47` produce byte-identical `food_entry` +
  `fasting_window` DDL; UNIQUE(deviceId,loggedAt,name,kcal) enforced; both
  migrations pinned by tests + `schema_oracle.json` updated both copies.
- AC-02: `Tools/FoodOracle` stdout matches the Kotlin oracle test literals
  byte-for-byte (logical-day keys across the 04:00 boundary and a DST day,
  meal grouping, moment-on-day).
- AC-03: `saveFoodEntries` re-banks `calories_in` (+known macros) under
  `food-log` in `metricSeries` in the same transaction; editing an entry to a
  different day re-banks BOTH days; delete re-banks.
- AC-04: A 00:30 entry lands on the previous logical day; a 04:30 entry on the
  new one (store + pure tests both platforms).
- AC-05: `meals()` grouping verified — picked-meal equality joins across a gap,
  unpicked entries within 45 min join, wider split.
- AC-06: `food_entry`/`fasting_window` in both `SyncStreams.mutable` +
  `TableRegistry` + Flyway V21; `.movabak` round-trip preserves food rows.
- AC-07: Food page renders day totals + meal groups + add/edit/delete on all
  four shells (StrandTests where reachable + Android unit tests).
- AC-08: `Tools/check.sh` — all legs PASS (incl. parity-governance with the new
  claims/dispositions, i18n-coverage, app-build covering the new StrandTests).

## Scope and out of scope

In scope: the two tables, store ops + re-bank, `LogicalDay`/`MealKind`/`meals`
pure twins, repo facades, per-shell Food page + entry UI, sync/backup
registration, i18n, tests.
Out of scope: everything else in the fork's food surface — food catalogue /
BLS pack / barcode / search / favourites / custom foods / recipes & pots /
photo logging / coach food tools / nutrient detail (all spec B+),
`FastingTimer` semantics + the fasting question flow (spec C — the
`fastingWindow` table lands now only to avoid a second migration bump),
Health/Health Connect **write-back** (`healthId`), `FoodDayComplete`,
nutrition score, the week strip and energy-plan reconciliation, coach
integration, and any change to the nutrition-CSV import path.

## UI wireframe

```text
Food — one logical day (all shells)
┌─────────────────────────────────────┐
│ ‹ 2026-12-28 ›      Today           │  ← logical-day picker
├─────────────────────────────────────┤
│ Day total              1 840 kcal   │  ← banked from metricSeries sum
├─────────────────────────────────────┤
│ Breakfast              09:12        │
│   Oat latte               240 kcal  │
│   Eggs + toast            410 kcal  │
│ Lunch                    13:40      │
│   Canteen                 600 kcal  │  "about 600 kcal at the canteen"
│   ↳ note: off-menu day              │
│ Snack                    00:30      │
│   Crackers                590 kcal  │  ← belongs to THIS logical day
├─────────────────────────────────────┤
│                 [ + Log food ]      │
└─────────────────────────────────────┘

Log food (sheet)
┌─────────────────────────────────────┐
│ Name        [ Canteen          ]    │
│ kcal        [ 600              ]    │
│ Macros      [P] [C] [F]  (optional) │
│ When        2026-12-28  13:40       │  ← day+time; logical day derived
│ Meal        (— pick —)  snack       │
│ Note        [ off-menu day      ]   │
│                        [ Save ]     │
└─────────────────────────────────────┘
```

## Test plan (by AC)

- Migration both stores + `schema_oracle.json` both copies + committed
  `roomSchemas/…/47.json`.
- `FoodLogStoreTests` (WhoopStore) + `FoodStoreTest` (Kotlin, fake-DAO idiom
  from `BodyWeightStoreTest`): upsert/dedup, range reads in eating order,
  `isValid` rejections, re-bank incl. day-move and delete.
- `LogicalDayTests`/`MealKindTests`/`FoodLogMealsTests` (Swift package) +
  oracle literals (Kotlin `FoodSwiftOracleTest`).
- `BackupSyncRoundTripTests` extension + `BackupSyncFileIoTest` `holdsData`.
- `Tools/check.sh` + `Tools/i18n_audit.py --ci origin/main` + parity refresh.
