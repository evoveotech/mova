# 004 — Amazfit / Zepp deep streams

> **Status:** DRAFT
> **Branch:** `devin/004-amazfit-zepp-deep-streams` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Extend the shipped Huami-family lane (`sourceKind: .huami` — Amazfit / Zepp incl.
Helio, currently best-effort live HR) to the deep streams: the encrypted Huami BLE
channel unlocked by a **one-time user-pasted vendor key**, carrying history drain,
sleep, and richer signals. MOVA never logs into the vendor cloud.

## User stories

- As a user with an Amazfit/Zepp device, I can paste my device key once and get the
  deep data my band records — not just live HR.
- As a user, my key is stored locally in the platform secure store and never logged
  or transmitted anywhere but the band itself.

## Product reference

[`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md) Amazfit row:
"Encrypted Huami BLE — needs a one-time user-pasted vendor key (MOVA never logs
into the vendor cloud)." `PairedDevice.swift` `.huami` case documents the shipped
best-effort lane.

## Functional requirements

- FR-01: Key entry UX (paste-once, obscure, store in Keychain / EncryptedSharedPreferences);
  "needs pairing we can't do" honest fallback stays for missing/incorrect keys.
- FR-02: Huami auth handshake + encrypted channel re-derived from public community
  research (never copied); session keys device-local.
- FR-03: History drain → existing `xiaomi-band`-style store shape / dailyMetric /
  sleepSession folds; live HR keeps working when the deep lane is unavailable.
- FR-04: BLE safety: every write is session-scoped and reversible; no command that
  can brick, wipe, or permanently alter the band (the contract's explicit bar).

## Non-functional requirements

- NFR-01: Never transmits the vendor key off-device; never logs it.
- NFR-02: Parity contract on stored values; crypto helpers pure + oracle-tested.
- NFR-03: WHOOP isolation unchanged.

## Scope and out of scope

In scope: key UX, handshake, encrypted channel, history drain of signals the band
exposes. Out of scope: Zepp/cloud account sync, firmware features, Helio-exclusive
streams the device doesn't expose over documented GATT.

## Existing reusable components

`HuamiHRSource` (Swift + Kotlin) — the lane to extend; `sourceKind: .huami` registry
arm; `UnlistedBrand` add-device tier; secure-store precedents.

## Affected source files

`Strand/BLE/HuamiHRSource.swift` (extend) or `HuamiDeepSource.swift` (new);
`android/…/ble` twin; key-entry UI in the add-device wizard; secure storage.

## Dependencies on other features

None in the queue. Hardware-gated: needs an Amazfit/Zepp device + a real vendor key.

## Cross-platform parity plan

Crypto + frame construction pure helpers, oracle-tested; stored rows identical.

## Measurable acceptance criteria

- AC-01: Key entry persists in secure storage; wrong key → honest error, no lockout.
- AC-02: Handshake + encrypted channel validated on a physical device.
- AC-03: Drained history lands under the huami device id, dedup-safe on re-drain.
- AC-04: Live HR lane unaffected when the deep lane is unconfigured.

## Automated testing requirements

Pure crypto/frame unit tests (oracle twins); source state-machine tests.

## Manual validation requirements

Physical Amazfit or Zepp device with a user-extracted key; record device model and
firmware in PROGRESS.md.

## Definition of Done

Deep lane works on hardware or is recorded BLOCKED with evidence; parity green;
PROGRESS.md updated.
