# 009 — Per-strap step calibration sync

> **Status:** DRAFT
> **Branch:** `devin/009-per-strap-calibration-sync` · **Depends on:** unified-profile-sync (merged #2366); strap-identity design · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Sync the user's **manual** step-calibration factor per *physical strap* across
their devices — so two signed-in devices worn with the same WHOOP share its manual
`ticksPerStep` factor, while a second strap or an unidentifiable one never inherits
it. Automatically fitted calibration stays device-local.

## User stories

- As a user with MOVA on two devices and one strap, my manual step calibration
  follows the strap, not the phone.
- As a user with two straps, each keeps its own factor — never crossed.

## Product reference

[`docs/proposals/unified-profile-sync.md`](../docs/proposals/unified-profile-sync.md)
§4 follow-up table (strap step calibration row): sync manual ticks-per-step **per
physical strap**, not a single user default; establish shared strap identity first
(a platform-local Bluetooth identifier or the generic `my-whoop` label is
insufficient); keep automatically fitted calibration local.

## Functional requirements

- FR-01: Strap identity: derive a stable, privacy-preserving strap identifier usable
  on both platforms (serial/advertised identity where the protocol exposes it —
  investigate; explicitly NOT the platform BLE UUID, which differs per phone).
- FR-02: Sync shape: `strapCalibration: { strapId → { manualTicksPerStep,
  fieldTimestamp } }` inside (or alongside) the profile document, under the same
  per-field LWW merge.
- FR-03: Only the **manual** factor syncs — fitted coefficient / sample days /
  confidence / banked-motion state remain device-local engine output.
- FR-04: Unknown/new strap id → no inheritance; the device keeps its own value.

## Non-functional requirements

- NFR-01: Parity — merge semantics identical, oracle-tested per the profile-merge
  precedent.
- NFR-02: Signed-out users unaffected; the strap id never leaves the device without
  an account.
- NFR-03: No regressions to the WHOOP step pipeline.

## Scope and out of scope

In scope: strap identity + keyed sync field + merge. Out of scope: fitted
calibration sync, per-strap *other* settings, strap rename/fleet management UX.

## Existing reusable components

`user_profile` document + `fieldTimestamps` LWW merge (#2366); `ProfileStore` twins;
strap identity signals in the protocol layer (serial wherever available).

## Affected source files

`server/` (if the document schema moves), sync clients both platforms,
`ProfileStore`, WHOOP strap-identity surface (`WhoopProtocol`), Android twins.

## Dependencies on other features

Unified profile (#2366). Internal dependency: the strap-identity investigation
(FR-01) gates everything else — if no stable identity exists, record BLOCKED.

## Cross-platform parity plan

Merge oracle per the §5 matrix precedent in unified-profile-sync: Swift standalone
stdout pasted verbatim into the Kotlin expected literal, plus the mirror test.

## Measurable acceptance criteria

- AC-01: Same physical strap on two receivers gets the manual factor; a second
  strap or unidentified strap does not.
- AC-02: Fitted calibration state never appears in the synced payload.
- AC-03: LWW merge matrix cases pass identically on both platforms.

## Automated testing requirements

Oracle merge tests both directions; strap-identity derivation tests.

## Manual validation requirements

Two signed-in devices + at least one WHOOP strap (two straps for the isolation
case); record what identity signal the strap actually exposes.

## Definition of Done

Per-strap sync validated end-to-end, or BLOCKED on FR-01 with evidence recorded.
Parity green; PROGRESS.md updated.
