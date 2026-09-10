# Production Readiness Gap Analysis

**Date:** 2026-09-10
**Status:** NOT production-ready. This document lists what is verified, what
remains open, and what cannot be closed in the current development environment.

## Verified (TESTED against real PostgreSQL 16)

| Component | Tests | Status |
|---|---|---|
| Auth API (register, login, refresh, logout) | 4 | TESTED |
| Account deletion / right-to-erasure (GDPR Art. 17) | 2 | TESTED |
| OAuth JWKS signature verification (valid, tampered, wrong iss/aud, expired) | 5 | TESTED |
| Envelope encryption (round-trip, ciphertext ≠ plaintext) | 2 | TESTED |
| Row-level security (cross-user isolation, WITH CHECK) | 2 | TESTED |
| Sync API (upload, pull, upsert, unknown table, etc.) | 14 | TESTED |
| **Total** | **29** | **ALL PASS** |

## Verified (COMPILED, not runtime-tested)

| Component | Status |
|---|---|
| Android sync client (`com.noop.sync`) | COMPILED via `gradlew :app:compileFullDebugKotlin` |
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

3. **Secret manager integration** — `JWT_SECRET`, `NOOP_ENCRYPTION_MASTER_KEY`,
   `DB_PASSWORD`, and admin bootstrap credentials are raw env vars. Production
   should use Google Secret Manager, AWS Secrets Manager, or equivalent.

4. **Key rotation policy** — DEK rotation (re-wrapping with a new KEK version)
   is not implemented. The schema supports it (`kek_version` column), but the
   rotation job is not built.

5. **PostgreSQL TDE / disk encryption** — deployment-level encryption at rest
   (Cloud SQL encryption, LUKS, etc.) is not configured. `pgcrypto` provides
   column-level encryption via envelope encryption, but the disk itself is not
   encrypted in the dev environment.

6. **Production DB role** — the app must connect as `noop_app` (non-superuser,
   NOBYPASSRLS) in production, not the bootstrap/migration superuser. The V13
   migration creates the role; the deployment config must use it. The dev/test
   environment uses the superuser `noop` (RLS is bypassed, verified via
   `SET ROLE noop_app` in tests).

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

- The server compiles, all 29 tests pass, all 13 Flyway migrations run clean.
- RLS, envelope encryption, OAuth JWKS verification, right-to-erasure, and
  audit logging are implemented and tested.
- The Android sync client compiles.
- The wire protocol is documented (`docs/SYNC_PROTOCOL.md`).
- ADRs 015 (envelope encryption) and 016 (RLS) document the design.

## What is NOT ready

- Production deployment with real KMS, TLS, secret manager, and a non-superuser
  DB role.
- Swift sync client (not compiled).
- Platform builds (.apk / .ipa).
- Load and security testing.
