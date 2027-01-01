# ROADMAP.md — numbered feature roadmap

The numbered feature queue for spec-driven development (see
[`DEVELOPMENT.md`](DEVELOPMENT.md)). Each row links its `specs/NNN-*.md` contract.
Numbering is dependency order, not strict chronological order. Per-brand protocol
facts and per-device status live in
[`DEVICE_SUPPORT_ROADMAP.md`](DEVICE_SUPPORT_ROADMAP.md); product scope boundaries in
[`SCOPE.md`](SCOPE.md).

| # | Spec | Theme | Status |
|---|------|-------|--------|
| 001 | [Polar PMD live source](../specs/001-polar-pmd-live-source.md) | Device lane — Polar H10/Verity/OH1 PPI (HR + IBI) over PMD | IMPLEMENTING |
| 002 | [Fitbit / Google Health import](../specs/002-fitbit-google-health-import.md) | Import lane — Google Health API (Fitbit Web API sunsets Sept 2026) | DRAFT |
| 003 | [Garmin live + deep data](../specs/003-garmin-deep-data.md) | Device lane — researched, not built | DRAFT |
| 004 | [Amazfit / Zepp deep streams](../specs/004-amazfit-zepp-deep-streams.md) | Device lane — user-pasted vendor key, Huami BLE | DRAFT |
| 005 | [Xiaomi Smart Band live BLE](../specs/005-xiaomi-live-ble-sync.md) | Device lane — protobuf-v2 + AES-CCM over existing store shape | DRAFT |
| 006 | [Oura BLE ring — shipped support](../specs/006-oura-ble-shipping.md) | Device lane — un-gate the clean-room ring lane | DRAFT |
| 007 | [Profile prefill (HealthKit / Health Connect)](../specs/007-profile-prefill.md) | Hosted backend — onboarding profile shortcut | DRAFT |
| 008 | [Avatar sync (profile v2)](../specs/008-avatar-sync.md) | Hosted backend — account-scoped image resource | DRAFT |
| 009 | [Per-strap step calibration sync](../specs/009-per-strap-calibration-sync.md) | Hosted backend — shared strap identity + per-strap factor | DRAFT |
| 010 | [End-to-end encryption for hosted sync](../specs/010-e2e-encryption.md) | Hosted backend — client-held keys, v2 | DRAFT |
| 035 | [Per-stream sync status surface](../specs/035-sync-status-surface.md) | Hosted backend — last-synced-per-stream from existing cursors + status() | DRAFT |
| 037 | [Guided device migration / reinstall restore](../specs/037-guided-restore.md) | Hosted backend — sign-in → visible drain → restored summary in onboarding | DRAFT |
| 038 | [Server-side .movabak backup slot](../specs/038-movabak-slot.md) | Hosted backend — one envelope-encrypted whole-db backup per account, upload/restore/delete from Backup & Sync | DRAFT |
| 039 | [Coach / partner read-sharing](../specs/039-read-sharing.md) | Hosted backend — opt-in revocable read-only share links + `shared.html` viewer | DRAFT |

## Recently landed (context, not queue)

- Generic-source-scores P1–P7 (watch-only score suite) — merged #2360.
- Hosted-sync accounts: OAuth sign-up, email verification, background cadence — #2365.
- Unified profile sync: encrypted `user_profile` + provider visibility — #2366.
- Local Gate / `Tools/check.sh` pre-push verification — #2358/#2359.

New features enter at the next free number; do not renumber accepted specs.
