# ADR-015: Defense-in-depth encryption at rest

**Status:** Accepted — 2026-09-10
**Context:** [`docs/proposals/scope-change-hosted-backend.md`](../../proposals/scope-change-hosted-backend.md) §3.3 (accepted), [`docs/SCOPE.md`](../../SCOPE.md) §"Hosted backend"

## Context

The hosted backend stores biometric data (HR, HRV, SpO₂, sleep, skin temp) for
multiple opt-in users. The accepted scope change requires that "all features
store data securely" with envelope encryption at rest, KMS-managed per-tenant
keys, and per-user data isolation. This ADR records the defense-in-depth strategy
chosen (the user selected "Both": storage-layer encryption **and** app-level
envelope encryption).

## Decision

Apply **two independent layers** of encryption at rest, so a compromise of one
layer does not expose plaintext biometrics:

1. **Storage layer — PostgreSQL volume / instance encryption (TDE-equivalent).**
   The database is deployed on encrypted volumes (managed Postgres with
   encryption-at-rest, or an encrypted docker-compose volume for self-hosted).
   This protects every column at the storage layer, transparent to the app.

2. **Application layer — per-tenant envelope encryption for biometric payloads.**
   Each user has a data-encryption key (DEK, AES-256), generated lazily, wrapped
   by a KMS-managed key-encryption key (KEK) and stored in `user_encryption_key`.
   The `EnvelopeEncryptionService` encrypts the BYTEA biometric payload columns
   (`frames_blob`, `samples`, `fields`) on write and decrypts on read, transparent
   to the authenticated client. Per-user DEKs mean one user's key cannot decrypt
   another user's payloads.

### What is encrypted at which layer

| Data | Storage layer (TDE) | App envelope (per-tenant DEK) |
|---|---|---|
| BYTEA biometric payloads (raw frames, waveforms, IMU, aux) | yes | **yes** (AES-256-GCM, per-user DEK) |
| Numeric biometric samples (HR, SpO₂, …) & TEXT JSON payloads | yes | no (covered by TDE + RLS) |
| Non-biometric bookkeeping (device registry, cursors) | yes | no |

The numeric biometric columns are not app-encrypted because retrofitting
column-level encryption onto the generic 27-table typed schema would require a
schema rewrite (INTEGER → BYTEA) that breaks the wire contract and the tested
upsert/pull path. TDE + row-level security + TLS cover them; the app envelope
covers the highest-value opaque payloads with per-tenant key separation.

### Key management

- `KeyManagementService` interface: `wrapDek` / `unwrapDek` / `kekVersion`.
- `EnvKeyManagementService` (profile `!kms`): dev/self-hosted fallback — the KEK
  is derived from `noop.encryption.master-key` (base64/hex/passphrase). Logged
  loudly when the insecure dev default is used.
- Production: a KMS-backed bean (AWS KMS / GCP KMS / Vault) activated under the
  `kms` profile; the KEK never leaves the KMS, wrap/unwrap happen there.

### Supporting controls

- **TLS 1.2+ in transit** (HSTS, no plaintext fallback) — data is plaintext only
  on the wire between authenticated client and server.
- **Row-level security** (ADR-016) — per-user isolation as a second layer beyond
  the app-level `user_id` filter.
- **Right-to-erasure** — `DELETE /api/v1/account` anonymizes PII and deletes the
  user's data rows + DEK (deleting the DEK cryptographically erases the encrypted
  payloads even if a backup survives).

## Consequences

- Biometric payloads are encrypted at two independent layers; a single-layer
  compromise does not reveal plaintext.
- Per-tenant DEKs add a per-request unwrap cost (acceptable; DEK is cached only
  in-memory for the request).
- Numeric biometric columns rely on TDE + RLS (not app envelope). This is a
  deliberate, documented trade-off against a full schema rewrite.
- Deleting a user's DEK is a cryptographic erasure path: surviving encrypted
  payloads become permanently unreadable.

## Verification

`EnvelopeEncryptionTest` proves the stored BYTEA column is ciphertext (length and
content differ from the plaintext) and that the authenticated client round-trips
the original plaintext via pull. 20/20 tests pass against real PostgreSQL.
