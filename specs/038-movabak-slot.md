# 038 — Server-side `.movabak` backup slot

> **Status:** IMPLEMENTING
> **Branch:** `devin/038-movabak-slot` · **Depends on:** hosted backend shipped (#2365), spec 037 (guided restore, merged) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

A signed-in user's only disaster-recovery copy today is a `.movabak` file they
exported by hand to a folder — a plaintext, unencrypted ZIP they are already
warned not to point at a cloud service they don't trust (#644). Meanwhile the
account's actual promise ("your history follows you") covers *row sync* only:
if the server copy is ever incomplete (pre-sync gap, sync disabled at the time,
a table that failed to drain), there is no whole-database checkpoint tied to
the account. This spec adds a **server-side `.movabak` slot**: one opaque,
envelope-encrypted backup blob per account, uploaded on demand from the Backup
& Sync screen, restorable onto a fresh install in two taps. It is the
account's safety net beneath row sync — and it makes the "export a readable
file to a cloud folder" path strictly optional.

## User stories

- As a signed-in user, I can upload my current database as a server backup
  with one tap, and see when the slot was last written and how large it is.
- As a user on a fresh install (or a phone whose local DB corrupted), I can
  sign in and restore my whole history from the server slot even if row sync
  is mid-drain or was never healthy.
- As a user, I can delete my server backup slot; deletion removes the payload
  row entirely.
- As a privacy-conscious user, the server copy is stored encrypted at rest
  under my per-user DEK — storage-layer access alone cannot read it.

## Product reference

[`docs/proposals/scope-change-hosted-backend.md`](../docs/proposals/scope-change-hosted-backend.md);
complements spec 037 (guided restore covers the row-sync path; this spec covers
the whole-file checkpoint). Builds on the V12 envelope-encryption layer
(ADR-015) that already protects bytea sync payloads at rest.

## Functional requirements

- FR-01: The server exposes **one backup slot per account**:
  - `PUT /api/v1/backup` — body is the raw `.movabak` bytes
    (`Content-Type: application/octet-stream`), optional `X-Mova-Backup-Sha256`
    and `X-Mova-Device-Label` headers. The server computes the SHA-256 of the
    received body itself and rejects (`422`) a body whose hash disagrees with
    the sent header. On success it envelope-encrypts the payload under the
    caller's DEK (`EnvelopeEncryptionService`) and upserts the single slot row.
    Response: the slot metadata JSON.
  - `GET /api/v1/backup/meta` — 200 with `{ bytes, sha256, uploadedAt,
    deviceLabel, appVersion }` or 404 when no slot exists.
  - `GET /api/v1/backup` — 200 with the decrypted bytes
    (`application/octet-stream`) or 404. Integrity is verified against the
    stored SHA-256 before serving; a corrupt blob returns `500`, never bytes.
  - `DELETE /api/v1/backup` — removes the slot row; 204 whether or not a slot
    existed (idempotent).
- FR-02: New `V22__user_backup.sql` Flyway migration: `user_backup` table
  (`user_id UUID PK REFERENCES user_account`, `payload BYTEA`, `payload_sha256
  CHAR(64)`, `payload_bytes BIGINT`, `device_label TEXT`, `app_version TEXT`,
  `uploaded_at TIMESTAMPTZ`), RLS tenant policy + `mova_app` DML grant per the
  V13/V15 pattern, and a comment noting the payload is envelope-encrypted.
- FR-03: Server-side size ceiling `mova.backup.max-bytes` (default 512 MiB
  compressed) enforced on the PUT body; `413` over the cap. The
  `RateLimitFilter` gains a `/backup` bucket (default 10/min) so slot churn
  cannot ride the generous pull bucket.
- FR-04: Both `SyncHttpClient` twins gain **raw-bytes transport**: a
  `PUT`/`POST` that sends an arbitrary body with a caller-chosen
  `Content-Type`, and a `GET` that returns raw `Data`/`ByteArray`. The pacing
  + retry layer (`maxAttempts`, `paceInterval`, 429/5xx backoff) applies
  unchanged — a backup upload is one request in the same serialized lane.
- FR-05: `HostedSyncStore` / `HostedSyncController` gain slot state +
  operations, identical across platforms:
  - `serverBackup: ServerBackupMeta?` (nil/unknown until `refreshBackupMeta()`
    runs; signed-out ⇒ always nil).
  - `uploadServerBackup()` — builds a `.movabak` via the existing headless
    export (`DataBackup.writeBackup(checkpoint:to:)` Swift /
    `DataBackup.writeBackupZip(dbFile:dest:settingsJson:)` Android) into a
    temp file, PUTs the bytes with the sha256 + device label headers, deletes
    the temp file in `defer`/`finally`, then refreshes `serverBackup`.
  - `restoreServerBackup()` — GETs the bytes, verifies the returned body's
    SHA-256 against the advertised `sha256` before touching disk, writes a
    temp file, then hands it to the existing import path
    (`DataBackup.restore(from:)` Swift / `DataBackup.importFrom(context:uri:)`
    Android). The import's own oversize/corrupt staging governs from there.
  - `deleteServerBackup()` — DELETE + refresh.
  - Sign-out / account reset clears `serverBackup`.
- FR-06: Backup & Sync surface gains a **"Server backup" card on both
  platforms** (Swift `BackupSyncView`, Android `BackupSyncScreen`), visible
  only when signed in: shows slot state ("No server backup yet" / "Saved
  <relative time> · <size> · from <device label>"), buttons **Upload now**,
  **Restore…** (disabled when no slot), **Delete** (destructive-confirmed), an
  in-flight spinner while any slot op runs, and a caption stating the honest
  security posture (see FR-08). Restore arms the SAME destructive confirmation
  the file-restore path uses ("Replace all current data …? This cannot be
  undone") — a server restore is a full-database overwrite.
- FR-07: Upload/restore failures surface in the card as the store's existing
  error text (timeout, 413 → "backup too large for the server slot", 404 on
  restore → "no server backup exists"). A successful restore ends in the same
  "relaunch required" outcome as a file restore — the local store is replaced,
  so nothing downstream re-reads stale state.
- FR-08: Honest security copy (the parity text): the card caption states the
  slot is stored **encrypted at rest on MOVA's servers** and that MOVA still
  technically holds the keys (server-side envelope encryption, not E2E — spec
  010 is the E2E answer and is explicitly out of scope here). This caption
  replaces nothing about the existing #644 plaintext-file warning — both are
  true at once and both must be said.

## Non-functional requirements

- NFR-01: A PUT streams or holds at most one slot-sized body in memory at a
  time; the server reads the request body once (no multipart, no chunked
  resume in v1).
- NFR-02: The export snapshot uses the existing WAL-checkpoint path
  (`checkpointForBackup`) — a failed checkpoint fails the upload loudly; we
  never ship a backup missing committed pages.
- NFR-03: No behavioral telemetry — the slot ops log through the existing
  operational `KpiService`/audit channels only.
- NFR-04: The slot is strictly additive: zero changes to row-sync behavior,
  cursors, or the `.movabak` file format itself.

## Scope and out of scope

In scope: server `V22` + `BackupController`/`BackupService` + rate-limit
bucket; `SyncHttpClient` raw transport both platforms; slot state +
upload/restore/delete in both orchestrators; the Server backup card in
`BackupSyncView`/`BackupSyncScreen`; i18n for the card.

Out of scope: scheduled/auto server backups (v1 is user-tapped only);
multiple/historical slots (one slot, upsert); partial exports; E2E encryption
of the payload (spec 010); exposing the slot in the admin dashboard beyond
what generic user-detail already shows; chunked/resumable upload.

## UI wireframe

```text
┌ Backup & Sync ────────────────────────────────┐
│ ┌ Server backup ────────────────────────────┐ │
│ │ Saved 3 days ago · 18.2 MB · from iPhone   │ │
│ │ Stored encrypted at rest on MOVA's         │ │
│ │ servers. MOVA holds the keys — it is not   │ │
│ │ end-to-end encrypted.                      │ │
│ │ [ Upload now ]  [ Restore… ]  [ Delete ]   │ │
│ └───────────────────────────────────────────┘ │
└────────────────────────────────────────────────┘
```

## Existing reusable components

- `EnvelopeEncryptionService` — per-user DEK AES-256-GCM; reuse verbatim
  (server `V12`/ADR-015).
- `SecurityUtils.currentUserId()` + existing `JwtAuthFilter` chain — auth is
  free via `anyRequest().authenticated()`.
- `DataBackup.writeBackup(checkpoint:to:)` (Swift) /
  `DataBackup.writeBackupZip(dbFile:dest:)` (Android) — headless export.
- `DataBackup.restore(from:)` / `DataBackup.importFrom(context:uri:)` — the
  validated import path incl. oversize + foreign-backup rejection.
- `RateLimitFilter` — add a third bucket, no new mechanism.
- `SyncHttpClient` pacing/retry lane — extend, don't bypass.

## Affected source files

- `server/src/main/resources/db/migration/V22__user_backup.sql` (new)
- `server/src/main/java/com/mova/server/sync/controller/BackupController.java` (new)
- `server/src/main/java/com/mova/server/sync/service/BackupService.java` (new)
- `server/src/main/java/com/mova/server/sync/dto/` backup DTOs (new)
- `server/src/main/java/com/mova/server/config/RateLimitFilter.java`
- `Strand/Sync/SyncHttpClient.swift`, `Strand/Sync/HostedSyncStore.swift`
- `Strand/Data/DataBackup.swift` (temp-file export helper only if needed)
- `Strand/Screens/BackupSyncView.swift`
- `android/app/src/main/java/com/mova/sync/SyncHttpClient.kt`,
  `…/HostedSyncController.kt`
- `android/app/src/main/java/com/mova/ui/BackupSyncScreen.kt`
- `Strand/Resources/Localizable.xcstrings`,
  `android/app/src/main/res/values*/` (new `server_backup.xml` sheet)
- `docs/PROGRESS.md`, `docs/ROADMAP.md`, `server/AGENTS.md` (endpoint list)

## Dependencies on other features

Spec 037 merged (same stores/controllers are touched — coordinate rebase if
037 is still in flight). Server deploy ordering: the endpoints must exist
before the client card ships to signed-in users, but the card is harmless
early (meta 404 ⇒ "No server backup yet").

## Cross-platform parity plan

The **wire protocol is the parity surface**: identical endpoint paths, header
names (`X-Mova-Backup-Sha256`, `X-Mova-Device-Label`), meta JSON field names
and casing, and status-code handling on both platforms — pinned by mirrored
tests asserting request construction and meta decode on each side. The
sha256-of-body contract is platform-neutral (hex string, lowercase).
Stored-value parity: the server stores what the client sent; no derivation
exists to drift. UI parity is feature-level (FR-06 layout may differ; the
states, buttons, and FR-08 caption must not).

## Measurable acceptance criteria

- AC-01: `PUT /api/v1/backup` with a `.movabak` body returns 200 + meta;
  `GET /api/v1/backup` returns bytes whose sha256 matches `meta.sha256`.
- AC-02: `PUT` with a mismatched `X-Mova-Backup-Sha256` header returns 422 and
  stores nothing.
- AC-03: `GET /api/v1/backup/meta` on a fresh account returns 404.
- AC-04: A second `PUT` replaces the slot (meta shows the new uploadedAt);
  `DELETE` then makes `GET`/`meta` 404 again.
- AC-05: A PUT body over `mova.backup.max-bytes` returns 413.
- AC-06: Cross-account isolation: user B's `GET`/`DELETE` never touches user
  A's slot (RLS + service-level user scoping).
- AC-07: Both clients show the Server backup card signed-in only; upload →
  card shows new meta; restore → destructive confirm → import → relaunch
  outcome, same as a file restore.

## Automated testing requirements

- Server: `BackupService`/`BackupController` tests under
  `server/src/test/java/com/mova/server/sync/` — round-trip put/get, sha
  mismatch 422, 404 paths, oversize 413, delete idempotency, user isolation.
- Android: `testFullDebugUnitTest` — request-construction + meta-decode tests
  for the new client methods; slot-state transitions.
- Swift: `StrandTests` — mirrored request/meta tests + store-state tests
  (on-demand CI; run locally).
- `Tools/check.sh` full run: i18n diff gate (new sheet × all locales),
  source-hygiene, compliance-guard.

## Manual validation requirements

Requires a running backend (`docker start mova-pg` + `mvn spring-boot:run`):
upload from a signed-in build, inspect the `user_backup` row (payload must be
non-readable ciphertext — starts with a random IV, not `PK\x03\x04`), delete
the local DB, restore via the card, relaunch, verify history is back. Record
in PROGRESS.md which environment validated this; "compiles" is not
validation.

## Definition of Done

- Server endpoints + V22 landed with tests green (`mvn test` for the new
  suite or documented manual run).
- Both clients implement FR-04..FR-08; mirrored tests green.
- `Tools/check.sh` all legs green.
- Manual validation per above recorded in PROGRESS.md.
- `server/AGENTS.md` endpoint list + ROADMAP/PROGRESS updated.
