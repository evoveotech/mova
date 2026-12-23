# 006 — Oura BLE ring: shipped support

> **Status:** DRAFT
> **Branch:** `devin/006-oura-ble-shipping` · **Depends on:** none (gated lane exists) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Move the clean-room Oura ring BLE lane from `UnlistedBrand`-gated experiment to
**shipped supported device**: live HR/IBI, history drain, sleep hypnogram, and
activity/HR coverage completed and hardware-validated across the ring generations
MOVA claims to support. MOVA computes its own Charge/Rest from raw signals and
never reads Oura's encrypted scores.

## User stories

- As a user with an Oura ring and no WHOOP, I can pair it as a first-class device
  and get live + historical data feeding MOVA's own scores.
- As a user, the adopt/key-install flow stays an explicit, confirmation-gated,
  one-time decision I can walk back.

## Product reference

[`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md) §"Oura Ring —
BLE (gated)" + [`docs/OURA_PROTOCOL.md`](../docs/OURA_PROTOCOL.md) (byte-level spec);
`Packages/OuraProtocol`, `OuraLiveSource`, `SourceCoordinator.makeOuraSource`, the
adopt wizard (`pendingAdoptDeviceId` / `adoptIntent`).

## Functional requirements

- FR-01: Inventory the remaining gaps vs OURA_PROTOCOL.md (history drain
  completeness, activity/HR research items) — the spec's first deliverable is a
  verified gap list, not code.
- FR-02: Close the gaps on both platforms; every inbound frame stays CRC-gated.
- FR-03: Un-gate: promoted from `UnlistedBrand` to a listed add-device tier only
  after hardware validation on each claimed generation (Gen 3 minimum; 4/5 as
  available).
- FR-04: Adopt flow unchanged in safety posture: explicit consent + confirmation
  gate for the `0x24` key install; a non-adopt session is read-only.
- FR-05: Capabilities honest per ring gen — a signal a gen can't produce stays "-".

## Non-functional requirements

- NFR-01: WHOOP isolation unchanged; the `.oura` SourceKind arm is the only
  integration surface.
- NFR-02: No encrypted-score reads, ever — MOVA's own scores only.
- NFR-03: Parity contract on stored values.

## Scope and out of scope

In scope: completing + un-gating the BLE lane. Out of scope: the shipped cloud
import lane's behavior, ring firmware tooling, Oura cloud accounts.

## Existing reusable components

`Packages/OuraProtocol` + `com.mova` Oura twins; `OuraLiveSource`; adopt wizard;
`UnlistedBrand` tier; night-band stand-down (`ouraNightBand`).

## Affected source files

`Strand/Oura/`, `Strand/BLE/OuraLiveSource.swift`, `SourceCoordinator.swift`,
add-device wizard surfaces, `android/…/ble` + `com.mova.oura` twins,
`DeviceBrandCatalog`, docs (`DEVICE_SUPPORT_ROADMAP.md`, `SCOPE.md`, `FEATURES.md`).

## Dependencies on other features

None. Hardware-gated: needs physical rings per claimed generation.

## Cross-platform parity plan

Already parity-bound protocol twins; new stored values oracle-tested.

## Measurable acceptance criteria

- AC-01: Gap list vs OURA_PROTOCOL.md recorded; each gap closed or descoped with a
  reason.
- AC-02: Full session (pair → handshake → live → drain) validated on hardware and
  recorded.
- AC-03: Ring appears as a listed, supported device post-un-gate; honest
  capabilities per gen.
- AC-04: WHOOP user unaffected (single-WHOOP no-regression check).

## Automated testing requirements

`swift test` in `Packages/OuraProtocol`; Kotlin `oura` tests; source state-machine
tests.

## Manual validation requirements

Physical Oura ring per claimed generation — Gen 3 required minimum.

## Definition of Done

Lane un-gated and validated on hardware, or remains gated with the gap list and
blockers recorded. Parity green; PROGRESS.md updated.
