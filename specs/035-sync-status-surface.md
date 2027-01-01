# 035 — Per-stream sync status surface

> **Status:** DRAFT
> **Branch:** `devin/035-sync-status-surface` · **Depends on:** hosted backend shipped (#2365), unified profile sync (#2366) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Hosted sync today is invisible: the Account & sync sheet shows a single global
"Last synced" timestamp, an aggregate uploaded/pulled count, and up to three raw
table-error strings. The client already holds everything needed for a real status
surface — per-table pull highwaters, per-table upload watermarks, last-pass
per-table errors, and the server's `GET /api/v1/sync/status` per-table
`{count, lastUpdatedAt}` report — but none of it reaches the user. This spec turns
those internals into a per-stream status surface: grouped, labelled streams
(Heart rate, Sleep, Workouts, …) each showing direction-level freshness, server
row counts, and attention states — so "sync exists" becomes something the user can
see and trust on both platforms.

## User stories

- As an account user, I can see which parts of my data synced recently and which
  are stale, instead of trusting one global timestamp.
- As an account user on a second device, I can confirm a specific stream (e.g.
  workouts) has arrived before I assume it is missing.
- As a support-savvy user, I can see which stream failed the last pass and the
  error string, without decoding table names myself.

## Product reference

[`docs/proposals/scope-change-hosted-backend.md`](../docs/proposals/scope-change-hosted-backend.md)
("their data … follows them across devices"); [`docs/SYNC_PROTOCOL.md`](../docs/SYNC_PROTOCOL.md).
The unique-axis goal: account features Forge-class offline apps cannot match.

## Functional requirements

- FR-01: A fixed **stream catalog** groups every table in `SyncStreams.all` into
  a small set of user-facing streams (see "Stream catalog" below). Membership,
  stream ids, and ordering are a platform-neutral constant — identical on both
  clients, oracle-verified.
- FR-02: For each stream the client derives, from existing persisted state only:
  last pull watermark (max `hw_<table>` over members), last upload watermark
  (max `ulw_<table>` over members), server-side row count + `lastUpdatedAt`
  when a fresh `status()` snapshot exists, and the last-pass error string of any
  member table.
- FR-03: A pure classifier maps each stream record to exactly one state:
  `neverSynced` (no watermarks, no server rows), `synced` (no pending local
  changes, no error), `pending` (local changes newer than last upload, or pull
  watermark behind the server's `lastUpdatedAt`), `attention` (a member table
  errored on the last pass). The classifier is a pure function — the parity
  oracle surface.
- FR-04: The Account & sync surface gains a collapsed-by-default **per-stream
  section** under the existing sync card (Swift `HostedSyncView`, Android
  `SyncAccountScreen`): one row per stream — label, state chip, relative
  freshness ("pulled 2 h ago · 4,231 on server"), and — for `attention` — the
  error string, selectable.
- FR-05: `status()` is fetched when the sheet opens while signed in and after
  each completed pass; a failed fetch degrades to client-only state (watermarks
  + errors), never blocks or fails a sync pass. No new network calls on the
  strap/BLE path.

## Non-functional requirements

- NFR-01: No behavioural telemetry. The surface renders only what sync already
  stores/reports; nothing new leaves the device.
- NFR-02: Offline/signed-out users see no section and trigger no calls — the
  account-optional boundary holds.
- NFR-03: The catalog + classifier are allocation-cheap pure functions over ≤ 50
  table names; no DB access, no I/O.
- NFR-04: All user-visible strings localized per the i18n diff gate (Apple keys
  × all locales + Android strings × all `values-*` dirs).

## Scope and out of scope

In scope: stream catalog + classifier twin (`Strand/Sync/`, `android/…/sync/`),
status plumbing in `HostedSyncStore` / `HostedSyncController`, UI section in both
account surfaces, oracle + unit tests, i18n.

**Out of scope — conflict-resolution UI.** The sync protocol merges rows by
`INSERT OR REPLACE` upsert on natural keys (client) / server natural-key upsert;
there is no conflict object, no divergent-row state, and nothing for a user to
resolve. A "conflict UI" would invent state the protocol does not have. Also out:
per-row browsing of synced data, server schema changes, sync cadence changes,
profile-sync details (separate `profileSyncStatus` line stays as-is).

## UI wireframe

```text
Sync
Uploads rows collected here and pulls rows from your other devices.
Last synced Jan 1, 2027 at 9:41 AM
42 uploaded · 1,208 pulled

▸ Per-stream sync                ← collapsed disclosure
  Heart rate      ✓ Synced   pulled 9:41 · 382k on server
  Sleep           ✓ Synced   pulled 9:41 · 214 on server
  Workouts        ↑ Pending  local changes since 8:12
  Vitals          ⚠ Attention — hr_sample: HTTP 429
  …
```

## Stream catalog

Fixed, ordered; every `SyncStreams.all` member appears exactly once:

| Stream id | Label | Member tables |
|---|---|---|
| `heart` | Heart rate | hr_sample, rr_interval, ppg_hr_sample, ppg_waveform_sample, ecg_waveform_sample |
| `sleep` | Sleep | sleep_session, sleep_state_sample, dismissed_sleep |
| `workouts` | Workouts | workout, live_session, dismissed_workout |
| `activity` | Activity & steps | step_sample, apple_step_hour, apple_daily, gravity_sample |
| `vitals` | Vitals | spo2_sample, skin_temp_sample, resp_sample, battery, v18_aux_sample, raw_imu_sample, raw_batch |
| `scores` | Daily scores | daily_metric, metric_series, score_input_provenance |
| `body` | Body & food | body_weight_entry, food_entry, fasting_window |
| `lift` | Lift log | lift_exercise, lift_program, lift_program_item, lift_session, lift_set |
| `devices` | Devices & imports | device, paired_device, day_ownership, oura_raw |
| `journal` | Journal & coaching | journal, lab_marker, coach_message |
| `system` | App events | event, cursors |

## Existing reusable components

- `SyncCursorStore` (Swift `Strand/Sync/SyncCursorStore.swift`, Kotlin
  `android/…/sync/SyncCursorStore.kt`) — per-table `getHighwater` /
  `getUploadWatermark`. Android's twin lacks the mutable-stamp API — the spec
  reads only the two watermark families both sides have.
- `SyncHttpClient.status()` → `SyncStatusResponse{tables:[{table,lastUpdatedAt,count}]}`
  — already called once per deep pass for the restore meter; reuse, do not add
  an endpoint.
- `SyncSummary` (per-table uploaded/pulled counts + `errors: [String]`) — already
  captured by both controllers after each pass.
- `SyncSectionCard` (Swift) / sync card composable (Android) — host surface.

## Affected source files

- New: `Strand/Sync/SyncStreamStatus.swift` (catalog + classifier twin),
  `android/app/src/main/java/com/mova/sync/SyncStreamStatus.kt`.
- Edit: `Strand/Sync/HostedSyncStore.swift`, `Strand/Screens/HostedSyncView.swift`,
  `android/…/sync/HostedSyncController.kt`, `android/…/ui/SyncAccountScreen.kt`,
  i18n files both platforms.
- Tests: `StrandTests` `SyncStreamStatusTests`, Android `SyncStreamStatusTest` +
  `SyncStreamSwiftOracleTest`; oracle tool under `Tools/` per the mirror-oracle
  precedent.

## Dependencies on other features

None — reads only existing cursors/summary/status. Later account-axis specs
(guided restore, sharing, backup slot) will reuse this surface.

## Cross-platform parity plan

The stream catalog (ordering + membership + ids) and the classifier are the
stored/computed parity surface. Per `AGENTS.md`: extract the pure Swift helper,
compile standalone (`swiftc -O`), run over the full input space (every stream ×
representative watermark/error/count states), paste stdout verbatim as expected
literals in `SyncStreamSwiftOracleTest`; add the mirror Swift test guarding the
other direction. UI wording may differ in locale files; state semantics may not.

## Measurable acceptance criteria

- AC-01: Signed-in user opens Account & sync → the per-stream section lists all
  11 catalog streams, each showing a state chip consistent with FR-03.
- AC-02: A table error in the last pass → that stream renders `attention` with
  the error string; other streams unaffected.
- AC-03: `swift test`/StrandTests + `testFullDebugUnitTest` green incl. the
  byte-identical oracle in both directions.
- AC-04: Signed-out → no section, no `status()` call (verifiable by proxy/no-op
  client).
- AC-05: Completing a pass refreshes stream rows in place — no relaunch needed.

## Automated testing requirements

- `StrandTests/SyncStreamStatusTests.swift` — catalog completeness (every
  `SyncStreams.all` member exactly once) + classifier cases. StrandTests runs
  under `xcodebuild … test` locally (no default CI).
- `android/app/src/test/…/SyncStreamStatusTest.kt` — same cases on the Kotlin twin.
- `android/app/src/test/…/SyncStreamSwiftOracleTest.kt` — pasted oracle stdout.
- Server: unchanged.

## Manual validation requirements

On a signed-in build pointed at a reachable server: open Account & sync, expand
the section, verify stream states against a known data set; force one table to
fail (e.g. kill server mid-pass) and confirm `attention` renders with the error.
Record build + server used in PROGRESS.md; note that real-device walkthrough is
pending if only simulator/Preview exercised.

## Definition of Done

- Catalog + classifier implemented and oracle-verified byte-identically both ways.
- UI live on both platforms with localized strings; i18n diff gate green.
- `Tools/check.sh` diff gates + `testFullDebugUnitTest` green; `xcodebuild` app
  build + StrandTests green (app-target code has no default CI).
- Manual validation recorded; spec status → IN REVIEW; PROGRESS.md + ROADMAP.md
  updated.
