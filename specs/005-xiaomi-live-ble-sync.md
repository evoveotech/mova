# 005 — Xiaomi Smart Band live BLE sync

> **Status:** DRAFT
> **Branch:** `devin/005-xiaomi-live-ble-sync` · **Depends on:** none (import lane shipped) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Add live BLE sync for Xiaomi Smart Band 8/9/10 — "Xiaomi protobuf v2" chunked
protobuf frames over a vendor GATT channel, AES-CCM encrypted after a nonce-exchange
handshake keyed by the user's extracted `encryptKey` — so the band streams history
directly instead of relying on the Mi Fitness DB import alone. The decode target and
store shape already exist: live sync is "only" transport + crypto + protobuf in
front of the shipped `xiaomi-band` fold.

## User stories

- As a user with a Mi Band, I can sync on demand ("Sync now") and get the same
  per-minute samples and sleep records the import lane produces — straight from the
  band, no phone-app round trip.
- As a user, my `encryptKey` is pasted once, stored in the platform secure store,
  and never logged or sent anywhere but the band.

## Product reference

[`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md) §"Xiaomi Smart
Band — live BLE sync (researched, not built)": protobuf-v2 stack, `0xFE95`
ecosystem service + custom data channel, `encryptKey` nonce handshake → AES-CCM +
HMAC, activity-sync data fetch, iOS foreground-sync caveat.

## Functional requirements

- FR-01: Key entry UX reusing the spec-004 pattern (paste once, secure-store, honest
  failure on wrong key).
- FR-02: Re-derived protobuf-v2 framing (length-prefixed chunked command/response)
  + nonce handshake + AES-CCM/HMAC session — pure, oracle-tested helpers; confirm
  service/char UUIDs against a real GATT dump of the target band before trusting
  any researched value.
- FR-03: Activity-sync request → streamed per-minute samples + sleep/stage records
  fold into the **existing** `xiaomi-band` store path (`XiaomiBandImporter` fold
  shape), dedup-safe against the import lane.
- FR-04: Foreground "Sync now" first; background BLE sync explicitly out of v1
  (free-signing limits on iOS).
- FR-05: BLE safety contract holds: session-scoped commands only.

## Non-functional requirements

- NFR-01: Community-research re-derivation bar (no GPL copies) — the roadmap names
  this the feasibility risk; if it exceeds tractable scope, record BLOCKED with
  evidence rather than shipping blind.
- NFR-02: Parity contract on stored values.
- NFR-03: WHOOP isolation unchanged; import lane unaffected.

## Scope and out of scope

In scope: handshake + channel + activity-sync fetch + fold. Out of scope: live HR
streaming (a separate stream type), firmware/DFU anything, Mi Fitness cloud,
background sync.

## Existing reusable components

`Packages/StrandImport/XiaomiBandImporter.swift` + `Strand/Data/XiaomiImporter.swift`
(the shipped decode + fold — live sync feeds the same shape); Huami key-paste UX
(spec 004); `HuamiHRSource` isolation pattern.

## Affected source files

New `Packages/XiaomiProtocol` (or StrandImport-internal pure module) + Kotlin twin;
`Strand/BLE/` source + coordinator arm; `android/…/ble` twin; key-entry UI.

## Dependencies on other features

None. Hardware-gated: needs a Mi Band 8/9/10 + extracted `encryptKey` in an
iterative BLE test loop.

## Cross-platform parity plan

Framing/crypto helpers oracle-tested; stored rows land in the already-parity-tested
`xiaomi-band` shape.

## Measurable acceptance criteria

- AC-01: GATT dump confirms/rejects the researched UUIDs before implementation —
  recorded in PROGRESS.md.
- AC-02: Handshake + activity sync completes on a physical band; stored rows match
  the import-lane shape and dedup on overlap.
- AC-03: Foreground "Sync now" completes a bounded history fetch; honest progress +
  failure states.

## Automated testing requirements

Pure protobuf/crypto unit tests (oracle twins); fold-shape tests reusing the
importer's fixtures.

## Manual validation requirements

Physical Mi Band (record model + firmware); iterative BLE test loop documented.

## Definition of Done

Tractable-path live sync validated on hardware, or BLOCKED with evidence and the
import lane unchanged. Parity green; PROGRESS.md updated.
