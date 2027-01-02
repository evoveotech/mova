# 001 — Polar PMD live source

> **Status:** IN REVIEW (code complete on both platforms; hardware validation pending)
> **Branch:** `devin/001-polar-pmd-live-source` · **Depends on:** none (decoders already shipped) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Give Polar straps a first-class HRV lane: when a Polar device exposes the documented
PMD service **and** its model catalog lists PPI (OH1 / Verity Sense — the optical
bands that do *not* send R-R on the standard service), MOVA requests the PPI stream
and feeds inter-beat intervals into the same live + persist funnel as `0x2A37`.
Pure PPI decode is already built and tested on both platforms; this spec wires the
live transport in front of it.

**Design revision (recorded during refine):** the original draft proposed a separate
`PolarPmdSource` class + `SourceKind.polarPmd`. Reviewing `PolarModel` and
`StandardHRSource` showed the additive arm is strictly better: Polar straps already
register `.liveBLE` and flow through `StandardHRSource` (which already imports
`PolarProtocol`), the H10's HRV arrives over standard R-R (it exposes no PPI), and a
separate kind would re-implement the whole 0x180D lane for catalog-verified non-PPI
models. The spec therefore implements PMD **inside** `StandardHRSource` as one more
additive service arm beside battery/RSC/CSC/CPS — no registry, wizard, or enum churn.

## User stories

- As a user with a Polar OH1 / Verity Sense, my band streams heart rate AND
  inter-beat intervals for HRV — not HR alone.
- As a user with a Polar H10/H9 or any non-Polar strap, nothing changes: HR + R-R
  keep arriving over the standard service, and the WHOOP path is untouched.

## Product reference

[`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md) §"Polar
Measurement Data (PMD)" — service/characteristic UUIDs, opcodes, per-model stream
matrix, and the two facts still unconfirmed on hardware (PPI flag polarity; `0xF0`
control-point response layout). Open item #421's connect path is already handled by
`switchToStrap`'s connect-by-identifier.

## Functional requirements

- FR-01: `StandardHRSource` discovers the PMD service (`FB005C80-…`) additively
  alongside the existing service set; a device without it is unaffected.
- FR-02: When the connected strap's `PolarModel.hrvPmdStream` lists PPI, write
  `PolarPmdControl.start(.ppi)` to the control point (`FB005C81-…`, write +
  indicate) and subscribe to the data char (`FB005C82-…`, notify). An unrecognised
  Polar model gets a read-only `getSettings(.ppi)` probe — never an unconfirmed
  stream start. A catalog-verified non-PPI model gets no PMD write at all.
- FR-03: PPI samples with `heartRate > 0` publish to `LiveState` (HR + IBI) and
  persist under the device's own `deviceId` through the existing buffer/flush →
  `persist` funnel; `hr == 0` ("no valid beat") is neither published nor persisted.
- FR-04: `blocker`-flagged intervals are kept out of the R-R stream (the one flag
  whose semantics are unambiguous). `skinContact*` flags persist **nowhere** — the
  polarity is unconfirmed on hardware, so PPI samples carry `contact: nil` / `null`
  rather than a possibly-inverted `STANDARD_HR_CONTACT` event.
- FR-05: `stop()` issues a best-effort `PolarPmdControl.stop(.ppi)` before tearing
  down — the measurement session is the reversible unit; nothing persists on the
  strap. Control-point `0xF0` replies are parsed for the strap log only; nothing
  branches on the unconfirmed response layout.

## Non-functional requirements

- NFR-01: WHOOP isolation — everything lives inside the existing isolated source;
  no new central/scanner, no new `SourceKind`, no coordinator or registry changes.
- NFR-02: No unconfirmed facts gate behavior (FR-04/FR-05).
- NFR-03: No new dependencies; all frame bytes come from `PmdControl`/`PmdDecoder`.

## Scope and out of scope

In scope: PPI stream lifecycle (start/stop/decode/publish) inside both
`StandardHRSource` twins. Out of scope: ECG/PPG/ACC decode, Polar recording-mode
APIs, history drain, a dedicated Polar device tier in the wizard, and #421's
WHOOP-radio-contention theory.

## Existing reusable components

`Packages/PolarProtocol` (`PmdDecoder`, `PmdControl`, `PolarModel` — all tested) and
`com.mova.polar` twins; `StandardHRSource`'s own-central lifecycle, buffer/flush,
battery + fitness-sensor additive-service pattern (the template this follows);
`LiveState` HR/IBI channel; `StandardHRMapping`/`StandardHrMapping` persist shape.

## Affected source files

`Strand/BLE/StandardHRSource.swift` and its faithful twin
`android/app/src/main/java/com/mova/ble/StandardHrSource.kt` — both only.

## Dependencies on other features

None — decoder packages are already shipped and green on both platforms.

## Cross-platform parity plan

The decode twins are already oracle-tested; the new parity surface is the persisted
mapping — both platforms persist PPI as `(hr, rr: [ppiMs], no contact)` through the
identical `insertHrSamples`-family funnel with identical gating (hr>0, blocker
drop). Pin with a Kotlin unit test feeding identical PPI frames through the same
sample-gating the Swift side applies.

## Measurable acceptance criteria

- AC-01: PPI is requested only on catalog-PPI models; unrecognised Polar models get
  the read-only probe; non-PPI models get no PMD write.
- AC-02: A synthetic PPI frame decodes to `(hr, ibiMs)` and reaches the same
  buffer/flush funnel as `0x2A37` samples on both platforms.
- AC-03: `stop()`/disconnect resets the lane and issues the stop command when armed;
  both are idempotent.
- AC-04: A non-Polar strap and a PMD-less Polar strap are byte-for-byte unaffected
  (no PMD discovery output changes their HR path).
- AC-05: On a physical OH1 / Verity Sense, live HR + IBI stream and persist
  (hardware-gated — recorded in PROGRESS.md).

## Automated testing requirements

`swift test` over `Packages/PolarProtocol` + `Packages/WhoopStore` stays green;
Kotlin `testFullDebugUnitTest` incl. `com.mova.polar` tests; app-target compile
`xcodebuild … -scheme Strand build` (no default CI covers it) +
`compileFullDebugKotlin`.

## Manual validation requirements

Physical Polar OH1 or Verity Sense: add device → connect → live HR + IBI → stop →
reconnect idempotent → switch back to WHOOP cleanly. Record model + firmware in
PROGRESS.md. Unvalidated hardware state is recorded, not claimed.

## Definition of Done

Both twins implemented, automated checks green, macOS app build green, hardware
validation recorded in PROGRESS.md (or recorded pending with code otherwise
complete), reviewer recorded, spec status updated.
