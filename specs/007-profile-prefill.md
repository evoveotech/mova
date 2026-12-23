# 007 — Profile prefill (HealthKit / Health Connect)

> **Status:** DRAFT
> **Branch:** `devin/007-profile-prefill` · **Depends on:** unified-profile-sync (merged #2366) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Offer a one-tap onboarding/Settings shortcut that prefills the body profile (date of
birth, sex, weight, height — and waist where available) from the platform health
store, so new users skip manual entry and the unified profile (spec-independent,
merged) starts populated.

## User stories

- As a new user, I can grant once and have my profile filled from Apple Health /
  Health Connect instead of typing every field.
- As a user, nothing writes back to the health store and nothing prefills without
  my explicit grant; every field stays editable afterwards.

## Product reference

[`docs/proposals/unified-profile-sync.md`](../docs/proposals/unified-profile-sync.md)
§6 open item: "HealthKit / Health Connect profile prefill (Bevel-style onboarding
shortcut)."

## Functional requirements

- FR-01: Read DOB/sex/weight/height (waist where exposed) from HealthKit (iOS/macOS
  where entitled) and Health Connect (Android); fields the store lacks stay unset.
- FR-02: Prefill is a suggestion, not an overwrite: only empty local fields are
  filled; a filled field is never clobbered.
- FR-03: Grant-denied → honest empty state, manual entry unchanged. Sideloaded iOS
  installs where the entitlement was stripped fail silently to the manual path.
- FR-04: Prefilled fields stamp `fieldTimestamps` at fill time so hosted-sync merge
  treats them as a local edit (consistent with the per-field LWW contract).
- FR-05: One-way read only: no writes to HealthKit/Health Connect.

## Non-functional requirements

- NFR-01: Works fully signed-out (offline rule); sign-in merely propagates the
  prefilled profile like any local edit.
- NFR-02: Entitlement-gated code behind `#if canImport(HealthKit)` + runtime probe.
- NFR-03: No new telemetry.

## Scope and out of scope

In scope: read + prefill + UX affordance in onboarding and the unified "You" screen.
Out of scope: continuous health-store sync of profile fields, avatar, HealthKit
workout/vitals reads (already covered elsewhere).

## Existing reusable components

`ProfileStore` (UserDefaults/SharedPreferences); `HealthKitBridge`
(`StrandiOS/Health/`) + entitlement/runtime-probe precedent; Health Connect reader
on Android; unified "You" screen (#2366).

## Affected source files

`Strand/`/`StrandiOS` profile + onboarding surfaces, `HealthKitBridge` (read
extension), `android/…/ui` + health-connect reader, `ProfileStore` twins.

## Dependencies on other features

Unified profile (#2366, merged) — prefill writes the same fields it introduced.

## Cross-platform parity plan

Field set + "fill only if empty" semantics identical; stored profile values
identical. Platform stores differ in what they expose — document per-field
coverage rather than forcing symmetry.

## Measurable acceptance criteria

- AC-01: Grant → fields filled where the store has them; empty fields untouched.
- AC-02: Existing user edits never overwritten by prefill.
- AC-03: Denied/stripped entitlement → clean manual path, no error surfaced as a
  failure.
- AC-04: Signed-in user sees prefilled fields propagate via the existing merge.

## Automated testing requirements

Prefill-merge unit tests (fill-only-if-empty, timestamp stamping); platform
health-reader tests behind mocks where the store API allows.

## Manual validation requirements

iOS build-from-source device with HealthKit data; Android device with Health
Connect; signed-in + signed-out runs.

## Definition of Done

Prefill live on both platforms behind grants, offline rule intact, tests green,
validation recorded in PROGRESS.md.
