# 003 — Garmin deep data

> **Status:** DRAFT
> **Branch:** `devin/003-garmin-deep-data` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Extend Garmin support beyond the shipped standard-HR broadcast lane (`sourceKind:
.liveBLE` via `GarminBroadcast`) to the deep data the device family exposes — sleep,
HRV/Body Battery equivalents, SpO₂, FIT activity detail — via locally re-derived
protocol work (community-research-informed, **never** GPLv3-copied).

## User stories

- As a user with a Garmin watch, I get more than live HR: sleep stages, HRV inputs,
  and workout detail land under my Garmin source.
- As a user, anything MOVA can't read stays blank — never estimated from another
  brand's model.

## Product reference

[`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md) Garmin row:
"Researched, not built." `Strand/BLE/GarminBroadcast.swift` documents the shipped
`liveBLE` broadcast lane this builds on.

## Functional requirements

- FR-01: FIT-file / activity detail decode for sessions the broadcast lane can't
  carry (per-record HR, laps, GPS where present) through the existing
  `activityFile`/`fileImport` store shapes.
- FR-02: Whatever live lane is feasible at clean-room depth (GATT services the
  device actually exposes) behind a dedicated `SourceKind` arm only if it adds
  capability beyond `liveBLE`; otherwise reuse `liveBLE`.
- FR-03: Garmin source rows register with honest capabilities — HR/HRV where IBI or
  HRV markers are actually delivered.
- FR-04: No vendor-cloud dependency: no Garmin Connect login; the lane is
  local BLE / file import only.

## Non-functional requirements

- NFR-01: Clean-room bar per `docs/CONTRIBUTING.md` — re-derived protocol facts with
  attribution, no copied decompiled/GPL code or literals.
- NFR-02: BLE safety contract: session-scoped writes only, CRC-gated inbound frames.
- NFR-03: Parity contract on stored values.

## Scope and out of scope

In scope: FIT detail import + the deepest clean-room live lane that is tractable.
Out of scope: Garmin Connect cloud sync, Body Battery emulation (MOVA computes its
own scores), paywalled/encrypted vendor services.

## Existing reusable components

`GarminBroadcast.swift` (shipped live BLE arm); activity-file importer (`.fit` is
already in the accepted set — verify what's decoded today before adding);
`StandardHRSource`; FIT decode precedent in `StrandImport`.

## Affected source files

`Strand/BLE/GarminBroadcast.swift` (extend) or new `GarminSource`; `StrandImport`
FIT decoder extensions; `android/…/ble` + `ingest` twins; `DeviceBrandCatalog`.

## Dependencies on other features

None. Hardware-gated: needs a Garmin device for live-lane validation.

## Cross-platform parity plan

FIT decode output and stored rows byte-identical; oracle-test the pure parsers.

## Measurable acceptance criteria

- AC-01: A real `.fit` activity yields the same parsed session on both platforms.
- AC-02: Garmin rows keep honest capabilities; nothing claimed that isn't decoded.
- AC-03: Live lane (if in scope per findings) streams on a physical Garmin device,
  recorded in PROGRESS.md.

## Automated testing requirements

FIT fixture tests in `StrandImport` + Kotlin twin; source-arm tests where siblings
have them.

## Manual validation requirements

Physical Garmin device for any live-lane claim; FIT fixtures from real exports
otherwise.

## Definition of Done

Deepest tractable lane shipped or explicitly descoped with reasons recorded; parity
green; hardware validation recorded or marked pending.
