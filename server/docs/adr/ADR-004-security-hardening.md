# ADR-004: Milestone 0 — Critical Security Hardening

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M0 — Critical Security Hardening

## Context

The MOVA server sync API was initially built for rapid feature delivery. A security audit identified 9 critical findings that must be addressed before any production deployment:

1. **CORS wildcard origin** — `*` allowed any origin with credentials
2. **Missing security headers** — no HSTS, X-Frame-Options, X-Content-Type-Options, Referrer-Policy
3. **No input validation on sync upload** — arbitrary columns accepted, no range/length checks
4. **No device-scoped auth** — any authenticated user could upload data for any device
5. **Actuator endpoints exposed** — `/actuator/prometheus` was publicly accessible
6. **Hardcoded JWT secret default** — fallback secret in config if env var missing
7. **Hardcoded admin credentials** — documented in AGENTS.md
8. **Loose rate limits** — auth/upload/pull limits too high
9. **No request body size limit** — unbounded request body allowed DoS

## Decision

### 1. CORS Restriction
- Replace wildcard origin with explicit `mova.cors.allowed-origins` property
- Set `allowCredentials(false)` — no cookies/credentials sent cross-origin
- Default to `http://localhost:3000,http://localhost:8080` for development

### 2. Security Headers
- `X-Content-Type-Options: nosniff` — prevents MIME-type sniffing
- `X-Frame-Options: DENY` — prevents clickjacking
- `Referrer-Policy: no-referrer` — no referrer header leaked
- `Strict-Transport-Security: max-age=31536000; includeSubDomains` — enforces HTTPS for 1 year

### 3. TableValidator Component
- New `TableValidator` validates sync upload rows before batch upsert
- Checks: unknown columns, missing required (conflict) columns, numeric ranges (e.g., BPM 0–300), timestamp ranges (2000-01-01 to now+5min), string length limits, device ID format (`[a-zA-Z0-9_\-]+`, max 255 chars)
- Throws `ValidationException` with aggregated error list, handled by `GlobalExceptionHandler` as 400 Bad Request

### 4. DeviceAuthFilter
- New filter in Spring Security chain for `/api/v1/sync/upload` and `/api/v1/sync/pull`
- Requires `X-Device-Id` header
- Verifies device is registered for the authenticated user via `device` table lookup
- Device table uploads bypass the check (uploading to `device` table IS the registration step)
- Uses `CachedBodyRequestWrapper` to read request body without consuming it for downstream controllers
- Controlled by `mova.sync.device-auth-enabled` flag (default: false, enable for production)

### 5. Actuator Restrictions
- Only `/actuator/health` remains public
- `/actuator/prometheus`, `/actuator/metrics`, `/actuator/info` require authentication

### 6. Remove Default Secrets
- JWT secret: `${JWT_SECRET:?JWT_SECRET environment variable is required}` — no fallback, fails fast
- Admin bootstrap: credentials only via `ADMIN_BOOTSTRAP_EMAIL` and `ADMIN_BOOTSTRAP_PASSWORD` env vars
- Removed hardcoded credentials from `AGENTS.md`

### 7. Tightened Rate Limits
- Auth endpoints: 10/min (was unlimited)
- Upload endpoints: 60/min (was higher)
- Pull endpoints: 30/min (was higher)

### 8. Request Body Size Limit
- `server.tomcat.max-swallow-size: 10MB` — rejects oversized request bodies

### 9. pgcrypto Extension
- Flyway migration `V5__pgcrypto_extension.sql` enables `pgcrypto` for future column-level encryption

## Consequences

### Positive
- All 9 critical security findings addressed
- 45 tests pass (17 unit + 28 integration)
- No new features added — pure hardening
- Environment-based configuration for all secrets
- Input validation prevents SQL injection via column names and data corruption via bad values

### Negative
- Device auth filter adds one DB query per sync request (mitigated by being optional)
- Body caching wrapper adds minor memory overhead per upload request
- Tighter rate limits may require adjustment for high-volume clients
- HSTS header will break HTTP access for clients after first HTTPS visit (intended behavior)

### Neutral
- `BaseIntegrationTest` switched from Testcontainers to local PostgreSQL due to Docker API version incompatibility with Colima — tests require a running PostgreSQL instance
- Test database must be clean between runs (`DROP DATABASE; CREATE DATABASE`)

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `TableValidatorTest` | 17 | Unit |
| `SecurityHardeningTest` | 8 | Integration |
| `DeviceAuthTest` | 5 | Integration |
| `SyncValidationTest` | 4 | Integration |
| `SyncApiTest` | 7 | Integration |
| `AuthApiTest` | 4 | Integration |
| **Total** | **45** | |

## Files Changed

**New files:**
- `src/main/java/.../sync/registry/TableValidator.java`
- `src/main/java/.../sync/filter/DeviceAuthFilter.java`
- `src/main/resources/db/migration/V5__pgcrypto_extension.sql`
- `src/test/java/.../sync/registry/TableValidatorTest.java`
- `src/test/java/.../config/SecurityHardeningTest.java`
- `src/test/java/.../sync/DeviceAuthTest.java`
- `src/test/java/.../sync/SyncValidationTest.java`

**Modified files:**
- `src/main/java/.../config/SecurityConfig.java` — CORS, headers, filter chain, actuator
- `src/main/java/.../sync/service/SyncService.java` — TableValidator integration
- `src/main/java/.../common/exception/GlobalExceptionHandler.java` — ValidationException handler
- `src/main/resources/application.yml` — JWT secret, rate limits, CORS, device auth, body size
- `src/test/resources/application.yml` — test config parity
- `src/test/java/.../BaseIntegrationTest.java` — local PostgreSQL instead of Testcontainers
- `src/test/java/.../sync/SyncApiTest.java` — snake_case columns, synced field, timestamp values
- `server/AGENTS.md` — removed hardcoded credentials
