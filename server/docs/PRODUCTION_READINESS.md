# Production Readiness Gap Analysis

**Date:** 2026-10-21 (supersedes the 2026-09-10 pass)
**Status:** STAGING-READY. All 45 integration tests pass twice consecutively
against real PostgreSQL 16 (Docker `mova-test-pg`), with migrations V1–V14
applied fresh. Remaining gaps are deployment-environment items (TLS, KMS,
secret manager, load/security testing) plus the mobile client work listed
below — the server itself is now current with the mobile schema (iOS v45 /
Android Room v39).

## Verified (TESTED against real PostgreSQL 16)

| Component | Tests | Status |
|---|---|---|
| Auth API (register, login, refresh, logout) — incl. 401 on bad creds, revoked-token reuse, malformed JWT, access-token-as-refresh | 8 | TESTED |
| Account deletion / right-to-erasure (GDPR Art. 17) | 2 | TESTED |
| OAuth JWKS signature verification (valid, tampered, wrong iss/aud, expired) | 5 | TESTED |
| Envelope encryption (round-trip, ciphertext ≠ plaintext) | 2 | TESTED |
| Row-level security (cross-user isolation, WITH CHECK) | 2 | TESTED |
| Sync API (upload, pull, upsert, unknown table, windowed delete, version 406, bool coercion, status `count` field, V14 columns/tables) | 26 | TESTED |
| **Total** | **45** | **ALL PASS ×2** |

## New since the last pass

- **V14 mobile schema parity** (iOS v36–v45 / Room v30–v39): `daily_metric`
  `avg_sdnn`+`skin_temp_c`+`sleep_hr_only`, `ppg_waveform_sample`
  `burst_index`+`base_code`, new `apple_step_hour` + `coach_message` tables,
  RLS policies + pull indexes on all post-V2 tables.
- **Wire-contract fixes:** `/sync/status` now emits `count` (was `rowCount` —
  broke the Swift decoder); `NOOP-Sync-Version`/`MOVA-Sync-Version` negotiation
  → 406 on unsupported; 4 MiB upload cap; `X-Source-Id` diagnostic header.
- **Windowed delete** for the four mutable streams (spec §6/§7.2) —
  `window:{deviceId,column,from,to}` on upload; delete is transactional with
  the upsert; window on an append stream → 400.
- **Auth hardening:** refresh tokens carry `jti` (rotation no longer collides
  on same-second reissue), refresh-type check enforced, malformed/expired JWTs
  → 401 not 500, bad credentials → 401, emails normalized to lowercase.
- **Repo hygiene:** `.gitignore` `Mova/` → `/Mova/` — the bare pattern was
  silently hiding ~15 source files under `com/mova/` from git.
- **Tests are rerunnable:** unique plus-tag emails per run; previously fixed
  addresses collided on the persistent test DB.
- **Server CI workflow** added (`.github/workflows/server.yml`: mvn verify
  against Postgres service + docker build smoke).
- `import_backup.py` covers the V14 tables/columns and tolerates older
  backups missing newer tables/columns.

## Verified (COMPILED, not runtime-tested)

| Component | Status |
|---|---|
| Android sync client (`com.mova.sync`) | COMPILED via `gradlew :app:compileFullDebugKotlin` |
| Server production `application.yml` | Config verified compatible with `TenantAwareDataSource` |

## SCAFFOLDED / BLOCKED

| Component | Status | Blocker |
|---|---|---|
| Swift sync client (`Strand/Sync/`) | SCAFFOLDED | No Swift toolchain on Windows — must compile on macOS/Xcode |
| Android `.apk` / `.aab` artifact | NOT PRODUCED | Needs `gradlew assembleFullDebug` + emulator/device test |
| iOS `.ipa` artifact | NOT PRODUCED | Needs Xcode + device/testflight |

## Open gaps (cannot be closed in this environment)

These require infrastructure, credentials, or toolchains not available here:

1. **Real cloud KMS adapter** — `EnvKeyManagementService` is environment-backed
   (SHA-256 of a passphrase or raw key). Production needs an AWS KMS / Google
   Cloud KMS / Azure Key Vault adapter implementing `KeyManagementService`.
   ADR-015 documents this gap.

2. **TLS termination** — the server runs plain HTTP. Production must terminate
   TLS 1.2+ at a load balancer, reverse proxy (nginx/Caddy), or via Spring's
   embedded TLS config. Not configured here.

3. **Secret manager integration** — `JWT_SECRET`, `MOVA_ENCRYPTION_MASTER_KEY`,
   `DB_PASSWORD`, and admin bootstrap credentials are raw env vars. Production
   should use Google Secret Manager, AWS Secrets Manager, or equivalent.

4. **Key rotation policy** — DEK rotation (re-wrapping with a new KEK version)
   is not implemented. The schema supports it (`kek_version` column), but the
   rotation job is not built.

5. **PostgreSQL TDE / disk encryption** — deployment-level encryption at rest
   (Cloud SQL encryption, LUKS, etc.) is not configured. `pgcrypto` provides
   column-level encryption via envelope encryption, but the disk itself is not
   encrypted in the dev environment.

6. **Production DB role** — the app must connect as `mova_app` (non-superuser,
   NOBYPASSRLS) in production, not the bootstrap/migration superuser. The V13
   migration creates the role; the deployment config must use it. The dev/test
   environment uses the superuser `mova` (RLS is bypassed, verified via
   `SET ROLE mova_app` in tests).

7. **Load testing** — no load test has been run. The Tomcat thread pool
   (400 max), HikariCP pool (50 max), and rate limits are configured but not
   validated under load.

8. **Security audit / penetration testing** — not performed. The code follows
   security best practices (RLS, envelope encryption, JWT rotation, JWKS
   verification, no-redirect HTTP client, audit logging), but has not been
   externally audited.

9. **Swift compilation** — the Swift sync client files are written but cannot
   be compiled on Windows. Must be verified on macOS with Xcode.

10. **Platform builds** — no `.apk` or `.ipa` has been produced. Android
    compilation is verified (Kotlin), but a full build artifact + device test
    has not been run.

## What IS ready for a staging deployment

- The server compiles, all 45 tests pass (twice consecutively, on a persistent
  DB), all 14 Flyway migrations run clean.
- Mobile schema parity through iOS v45 / Android Room v39; the wire contract
  now matches `docs/SYNC_PROTOCOL.md` (version negotiation, `count` field,
  windowed delete, size caps, `X-Source-Id`).
- RLS, envelope encryption, OAuth JWKS verification, right-to-erasure, and
  audit logging are implemented and tested.
- The Android sync client compiles.
- The wire protocol is documented (`docs/SYNC_PROTOCOL.md`).
- ADRs 015 (envelope encryption) and 016 (RLS) document the design.
- CI runs the suite against a real Postgres service on every server PR.

## What is NOT ready

- Production deployment with real KMS, TLS, secret manager, and a non-superuser
  DB role.
- **Mobile sync data sources** — neither platform implements
  `SyncLocalDataSource`/`SyncLocalStore` yet, so no client currently calls the
  server. The transport scaffold (auth, coordinator, HTTP client) exists on
  both; the DB read/write glue is the remaining mobile chunk.
- **Header-name divergence** — iOS sends `MOVA-Sync-Version`, Android sends
  `NOOP-Sync-Version`. The server accepts both; pick one canonical name.
- Swift sync client (not compiled — needs macOS/Xcode).
- Platform builds (.apk / .ipa).
- Load and security testing.
- Envelope encryption currently covers BYTEA payloads only. Spec §8 describes
  encrypting scalar biometric values too (bpm, hrv, spo2…) — not implemented;
  doing so would break the admin chart queries that read those columns.
