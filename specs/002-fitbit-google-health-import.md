# 002 — Fitbit / Google Health import lane

> **Status:** DRAFT
> **Branch:** `devin/002-fitbit-google-health-import` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Import a Fitbit user's history through the **Google Health** API — the successor
surface now that the Fitbit Web API sunsets September 2026 — as an off-by-default,
user-consented import lane that lands under a `fitbit` source id beside WHOOP/Apple/
Xiaomi/Oura.

## User stories

- As a user migrating off Fitbit, I can pull my historical vitals/sleep/workouts into
  MOVA without any data leaving the device except the one authorized API fetch.
- As a user, the import lane degrades honestly: signals the API doesn't return stay
  `nil`, never fabricated.

## Product reference

[`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md) Fitbit row:
"Researched, not built — build against Google Health API, off-by-default import."
Sibling precedent: the Oura cloud-import lane (off-by-default OAuth backfill).

## Functional requirements

- FR-01: OAuth consent flow (off by default; no MOVA server involved — token held in
  the platform keychain/credential store, never logged).
- FR-02: Fetch + fold the API's daily vitals (RHR, HRV where exposed, SpO₂, steps,
  kcal), sleep sessions with stage timelines into `CachedSleepSession`/`sleepSession`
  `stagesJSON`, and workouts with avg/max HR.
- FR-03: Day granularity and dedup keys identical across platforms; re-import is
  idempotent (upsert on natural keys).
- FR-04: Registry row: `brand "Fitbit"`, `sourceKind` matching the import precedent
  (`cloudImport`), honest capability set.
- FR-05: Workout strain uses the shipped `boutStrainEstimate` path where inputs are
  real — never fabricated.

## Non-functional requirements

- NFR-01: User-held credentials only; no MOVA-operated proxy for the fetch
  (consistent with the Oura cloud lane).
- NFR-02: Pagination/rate-limit handling with resume; bounded memory on large
  histories (#355 shape — stream, never retain).
- NFR-03: Parity contract on every stored value.

## Scope and out of scope

In scope: the import pipeline + consent + fold to existing store tables. Out of
scope: live BLE to Fitbit hardware, Fitbit-only proprietary metrics MOVA can't
honestly derive, any server-side token broker.

## Existing reusable components

Oura cloud-import OAuth + backfill pattern (`Strand/Oura/OuraSyncWriter.swift`,
`sourceKind: .cloudImport`); `WearableImporter` session-building shape; import
coordinator source detection; `boutStrainEstimate` (spec-independent, shipped).

## Affected source files

`Packages/StrandImport` (new `FitbitImporter` or Health-API importer) +
`Strand/Data/` glue; `android/…/ingest/` twin; Data Sources UI both platforms;
`DeviceBrandCatalog` arm.

## Dependencies on other features

None in the numbered queue. External: Google Health API surface confirmation —
verify which signals it actually returns before drafting FR-02's final field list.

## Cross-platform parity plan

All stored rows (dailyMetric, metricSeries keys, sleepSession stagesJSON, workouts)
byte-identical Swift ⇄ Kotlin; oracle-test the pure fold helpers.

## Measurable acceptance criteria

- AC-01: Off-by-default: no fetch without explicit consent; toggle removable without
  data loss.
- AC-02: Fixture API payload → identical stored rows on both platforms (oracle).
- AC-03: Re-import of the same window changes nothing (idempotent upsert).
- AC-04: Missing signals stay `nil`; sleep sessions carry real `stagesJSON` where
  the API returns stages.

## Automated testing requirements

`StrandImport` fixture tests; Kotlin ingest tests; store-shape tests.

## Manual validation requirements

Real Google Health / Fitbit account export on both platforms; confirm the imported
days appear under the `fitbit` source and win ownership only per the day-owner rules.

## Definition of Done

Lane shipped off-by-default on both platforms, parity oracle green, real-account
validation recorded, PROGRESS.md updated.
