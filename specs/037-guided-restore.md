# 037 — Guided device migration / reinstall restore

> **Status:** DRAFT
> **Branch:** `devin/037-guided-restore` · **Depends on:** hosted backend shipped (#2365), spec 035 (per-stream status surface, merged) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

"Sign in → your history is back" is the account's main promise, and today it is
invisible at exactly the moment it matters. Sign-in already kicks a `deep` pass
that drains the server's copy with a live `restoring = (pulled, expected)`
meter — but the onboarding Account step only shows a static "Signed in" card and
lets the user Continue into an empty app while gigabytes of history arrive
behind their back. On a reinstall or a new device there is no progress, no
completion, no "it worked". This spec makes the restore a guided, demo-able
flow: sign in during onboarding → watch the drain with determinate progress →
get a "your history is back" summary → Continue. The same meter enriches the
Account & sync sheet's restore line on both platforms.

## User stories

- As a user reinstalling MOVA, I sign in during onboarding and watch my history
  come back with a progress bar, so I trust the account actually restored me.
- As a user moving to a new phone, I see a "restored" summary naming what came
  back before I land in the app.
- As a user on a flaky connection, I can finish onboarding while the restore
  keeps running in the background — the restore never gates the app.
- As an already-signed-in user on a wiped/reinstalled device (session persisted),
  the Account step still offers me the restore surface instead of a bare
  "Signed in" card.

## Product reference

[`docs/proposals/scope-change-hosted-backend.md`](../docs/proposals/scope-change-hosted-backend.md)
("their data … follows them across devices worldwide (device migration, restore
on reinstall)"). The unique-axis goal: the account feature Forge-class offline
apps cannot match — and it must be *visible* to count.

## Functional requirements

- FR-01: Both sync orchestrators (`HostedSyncStore`, `HostedSyncController`)
  expose a deterministic **restore state** an observer can drive UI from:
  `idle` → `running(pulled, expected)` → `done(summary)` / `failed(message)`,
  where `expected = 0` renders indeterminate. The state is derived from the
  existing deep-pass machinery (`restoring` tuple, `lastSummary`, pass errors) —
  no new sync behavior, no new endpoints.
- FR-02: The onboarding Account step (Swift `OnboardingWizard.AccountStep`,
  Android `OnboardingScreen.AccountStep`) becomes two-stage while a sign-in-
  driven restore applies: stage one is the existing sign-in choice; on sign-in
  success (or when the step opens already-signed-in with a restore in flight)
  it swaps to a **restore stage**: title "Bringing your history back", a
  determinate progress bar when `expected > 0` (indeterminate otherwise), the
  "N of ~M rows" counter, and a single line naming what's arriving (e.g. "Heart
  rate, sleep, workouts" — the streams currently below watermark, per the spec
  035 catalog; static list is acceptable, live per-stream ticks are not
  required).
- FR-03: When the drain ends, the restore stage swaps to a **summary card**:
  "Your history is back" + pulled-row total + the count of streams that synced
  (spec 035 `streamStatuses`, `synced` count) or, when the account held no data,
  "Signed in — this device starts your history". Per-table drain errors render
  honestly: "restored with N table errors" plus the top error string. The
  wizard's Continue/advance proceeds from here.
- FR-04: **Never a gate.** A "Finish in background" affordance is always visible
  during the restore stage; choosing it advances the wizard while the drain
  continues (the pass is already detached from the wizard's lifetime — nothing
  is cancelled). A failed drain (e.g. server unreachable) shows the failure
  copy, a "Try again" (re-runs `syncNow(deep: true)`), and the same
  finish-in-background path — offline restore failure can never strand the
  user in onboarding.
- FR-05: The Account & sync sheet restore line upgrades from the bare "Sync in
  progress" spinner to the same meter: "Restoring your data — N of ~M" while
  `restoring != nil` (Swift `HostedSyncView`, Android `SyncAccountScreen`), and
  a one-shot "History restored — N rows" notice on drain completion when the
  pull count is non-trivial (≥ 1 pulled row).
- FR-06: Device-migration wording: when the step detects an existing local
  history (any sync watermark present) the restore stage's title reads
  "Syncing your devices" instead of "Bringing your history back" — merging is
  not restoring; the copy must not overclaim.

## Non-functional requirements

- NFR-01: No behavioural telemetry; the restore state renders only what sync
  already tracks. Nothing new leaves the device.
- NFR-02: Offline/no-account path untouched — skipping the Account step behaves
  exactly as today; signed-out surfaces make no calls.
- NFR-03: The restore never delays strap sync (the #1314 precedent stands —
  sync already runs as an independent background job; this spec is UI-only
  over it).
- NFR-04: All new user-visible strings localized per the i18n diff gate (Apple
  keys × all locales + Android strings × all `values-*` dirs).
- NFR-05: Restore state derivation is a pure function over (restoring,
  lastSummary, sign-in/session facts) — unit-testable without a network.

## Scope and out of scope

In scope: restore-state derivation on both orchestrators, the two-stage
onboarding Account step (progress + summary + finish-in-background + retry),
the upgraded account-sheet restore line, i18n, unit tests for the state
derivation.

**Out of scope:** `.movabak` import/restore (separate backup-slot spec), pausing
or resuming a drain mid-pass, partial-restore pickers, conflict resolution
(nonexistent per spec 035), QR/nearby device-to-device transfer, sign-out-and-
switch-account flows, any server-side change, sync cadence changes. Live
per-stream progress inside the restore stage is explicitly not required — the
meter is the demo, not a second status screen.

## UI wireframe

```text
Your data, your choice                          ← step title stays

  ┌──────────────────────────────────────────┐
  │  Bringing your history back              │
  │  ▓▓▓▓▓▓▓▓▓▓░░░░░░  12,408 of ~38,000       │
  │  Heart rate, sleep, workouts…            │
  │                                          │
  │  Finish in background                    │
  └──────────────────────────────────────────┘

  → (drain ends)

  ┌──────────────────────────────────────────┐
  │  ✓ Your history is back                  │
  │  38,012 rows restored · 9 streams synced │
  │                                          │
  │  [Continue]                              │
  └──────────────────────────────────────────┘
```

## Existing reusable components

- `restoring: (pulled, expected)` + `onPullProgress` — the live drain meter,
  already populated on every deep pass (Swift `HostedSyncStore`, Kotlin
  `HostedSyncController`).
- `SyncSummary` (`pulled` per-table counts, `errors`) — powers the FR-03 totals
  and error honesty.
- Spec 035 `SyncStreamCatalog` + `streamStatuses` — stream names for the "what's
  arriving" line and the synced-stream count in the summary.
- `SyncCursorStore` watermarks — the "existing local history" check for FR-06
  wording (any `hw_*`/`ulw_*` present = this is a merge, not a restore).
- `StepShell`, `MovaCard`, `MovaButton`, `StrandCard` — existing chrome; no new
  design components.
- `SyncOAuthFlow` — unchanged; its `didSignIn` callback feeds stage two exactly
  like the password path.

## Affected source files

- Edit: `Strand/Sync/HostedSyncStore.swift` (restore-state derivation),
  `Strand/Onboarding/OnboardingWizard.swift` (two-stage Account step),
  `Strand/Screens/HostedSyncView.swift` (metered restore line + completion
  notice).
- Edit: `android/…/sync/HostedSyncController.kt`,
  `android/…/ui/OnboardingScreen.kt`, `android/…/ui/SyncAccountScreen.kt`,
  i18n files both platforms.
- Tests: derivation unit tests both platforms (pure function — no oracle needed;
  the derivation is a thin mapper over UI-state inputs, and the oracle contract
  covers stored/computed parity, not view-state wording). If the derivation
  accrues branching worth pinning, add a small oracle the spec-035 way.

## Dependencies on other features

Spec 035 (merged) supplies the stream catalog/statuses the summary counts.
Later account-axis specs (backup slot, sharing) reuse the restore-state surface.

## Cross-platform parity plan

The restore-state derivation (inputs → phase) is the parity surface: same input
tuples must classify identically on both platforms — covered by mirrored unit
tests over the same case table (pulled/expected/errors/hasLocalHistory
combinations). Visual presentation is feature-level parity: determinate vs
indeterminate rendering may differ per platform idioms; the phases, copy
branches, and Continue/finish-in-background affordances may not.

## Measurable acceptance criteria

- AC-01: Fresh-install sign-in during onboarding → restore stage renders within
  the step, progress moves to completion, summary shows real pulled totals.
- AC-02: "Finish in background" during the drain advances the wizard; pulled
  rows continue to land (verify via stream surface / data appearing).
- AC-03: Account with zero server rows → summary renders the "starts your
  history" branch, not a fake restore count.
- AC-04: Drain failure (server down) → failure copy + Try again + finish in
  background; wizard is never trapped.
- AC-05: Account sheet shows "Restoring your data — N of ~M" during a drain and
  the completion notice after, both platforms.
- AC-06: Derivation unit tests green both platforms; i18n diff gate green.

## Automated testing requirements

- `StrandTests` — restore-state derivation cases (idle→running→done/failed,
  expected=0 indeterminate, zero-pull "starts history" branch, error honesty,
  hasLocalHistory wording switch).
- `android/app/src/test` — same case table on the Kotlin twin.
- Server: unchanged.

## Manual validation requirements

Demo path (the point of the feature): a build signed in to a staging account
with known data → wipe/reinstall → onboarding → sign in → record the progress,
summary, and post-onboarding data presence. Failure path: server unreachable
mid-drain. Record builds + server in PROGRESS.md; note simulator/emulator vs
real-device coverage honestly.

## Definition of Done

- Restore state derivation + two-stage Account step on both platforms;
  account-sheet meter live.
- All new strings localized; i18n diff gate green.
- `Tools/check.sh` diff gates + `testFullDebugUnitTest` green; `xcodebuild` app
  build + StrandTests green.
- Manual validation recorded; spec status → IN REVIEW; PROGRESS.md + ROADMAP.md
  updated.
