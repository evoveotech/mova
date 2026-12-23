# PROGRESS.md — spec implementation tracker

One row per spec; append a dated entry to the log when status, evidence, or next
action changes. Status vocabulary: DRAFT / IMPLEMENTING / IN REVIEW / ACCEPTED /
BLOCKED (see [`DEVELOPMENT.md`](DEVELOPMENT.md) §"Status honesty").

| Spec | Branch | Status | Automated checks | Manual / hardware validation | Reviewer | Next action |
|------|--------|--------|------------------|------------------------------|----------|-------------|
| [001 Polar PMD live source](../specs/001-polar-pmd-live-source.md) | `devin/001-polar-pmd-live-source` | IMPLEMENTING | `swift test` PolarProtocol 28/28; `compileFullDebugKotlin` + `testFullDebugUnitTest` green; xcodebuild macOS app build green | — pending (needs OH1/Verity strap; PPI flag polarity + 0xF0 layout unconfirmed) | — | Commit + PR; hardware validation on a PPI-capable Polar |
| [002 Fitbit / Google Health import](../specs/002-fitbit-google-health-import.md) | — | DRAFT | — | — | — | Spec review; Fitbit Web API sunsets Sept 2026 — confirm Google Health API surface |
| [003 Garmin deep data](../specs/003-garmin-deep-data.md) | — | DRAFT | — | — | — | Spec review |
| [004 Amazfit / Zepp deep streams](../specs/004-amazfit-zepp-deep-streams.md) | — | DRAFT | — | — | — | Spec review; key-paste UX precedent exists in Huami lane |
| [005 Xiaomi live BLE](../specs/005-xiaomi-live-ble-sync.md) | — | DRAFT | — | — | — | Spec review; protobuf-v2 re-derive is the big lift |
| [006 Oura BLE shipping](../specs/006-oura-ble-shipping.md) | — | DRAFT | — | — | — | Spec review; inventory remaining drain/activity gaps vs OURA_PROTOCOL.md |
| [007 Profile prefill](../specs/007-profile-prefill.md) | — | DRAFT | — | — | — | Spec review; depends on unified-profile follow-through |
| [008 Avatar sync](../specs/008-avatar-sync.md) | — | DRAFT | — | — | — | Spec review; server migration + upload path design |
| [009 Per-strap calibration sync](../specs/009-per-strap-calibration-sync.md) | — | DRAFT | — | — | — | Spec review; blocked on strap-identity design |
| [010 E2E encryption](../specs/010-e2e-encryption.md) | — | DRAFT | — | — | — | Spec review; key-management UX is the open question |

## Log

- 2026-12-24 — Spec-driven workflow adopted (`specs/`, this tracker,
  `docs/DEVELOPMENT.md`, `docs/ROADMAP.md`). Spec 001 branched as
  `devin/001-polar-pmd-live-source`.
- 2026-12-24 — Spec 001 code-complete on both platforms. Design: additive PMD
  lane inside `StandardHRSource`/`StandardHrSource` (Polar straps stay
  `.liveBLE`; no new SourceKind). The start-vs-probe-vs-nothing decision lives
  in one pure, tested helper — `PolarPmdControl.sessionRequest(for:)` — on both
  platforms. Verified: PolarProtocol `swift test` 28/28, Android
  `compileFullDebugKotlin` + `testFullDebugUnitTest` (incl. 10 `PmdControlTest`
  cases), macOS `xcodebuild -scheme Strand` build. Open: hardware run on an
  OH1/Verity Sense (PPI flag polarity and the `0xF0` response layout are
  documented-but-unconfirmed per DEVICE_SUPPORT_ROADMAP §PMD).
