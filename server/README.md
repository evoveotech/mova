# MOVA Cloud Server

Java Spring Boot backend that provides per-user cloud storage for all MOVA data.
This is a deliberate product pivot from MOVA's original offline-only stance —
the server mirrors every on-device SQLite/Room table to PostgreSQL with
per-user isolation.

## Stack

- **Java 21** + **Spring Boot 3.3**
- **PostgreSQL 16** (via Flyway migrations)
- **JWT** auth (email+password + OAuth Google/Apple)
- **JdbcTemplate** with native PostgreSQL `ON CONFLICT` upserts for sync

## Quick start

### Prerequisites

- Java 21+
- Maven 3.9+
- PostgreSQL 16+ (or Docker)

### Run PostgreSQL

```bash
docker run -d --name mova-pg \
  -e POSTGRES_DB=mova \
  -e POSTGRES_USER=mova \
  -e POSTGRES_PASSWORD=mova \
  -p 5432:5432 \
  postgres:16-alpine
```

### Build and run

```bash
cd server
mvn spring-boot:run
```

The API is available at `http://localhost:8080`.

### Configuration

All settings are environment-variable driven (see `application.yml`):

| Variable | Default | Description |
|---|---|---|
| `DB_URL` | `jdbc:postgresql://localhost:5432/mova` | PostgreSQL JDBC URL |
| `DB_USERNAME` | `mova` | DB username |
| `DB_PASSWORD` | `mova` | DB password |
| `JWT_SECRET` | **required** | HMAC-SHA256 key (min 256 bits) |
| `MOVA_ENCRYPTION_MASTER_KEY` | *(dev default)* | Envelope-encryption KEK (base64/hex/passphrase) — use a KMS in production |
| `ADMIN_BOOTSTRAP_EMAIL` | *(empty)* | Bootstrap super-admin email (first start) |
| `ADMIN_BOOTSTRAP_PASSWORD` | *(empty)* | Bootstrap super-admin password (first start) |
| `GOOGLE_OAUTH_CLIENT_ID` | *(empty)* | Google OIDC audience for ID-token verification |
| `APPLE_OAUTH_CLIENT_ID` | *(empty)* | Apple Sign-In OIDC audience for ID-token verification |
| `SYNC_QUOTA_ENABLED` | `true` | Per-user row quota enforcement on upload |
| `SYNC_DEFAULT_QUOTA_ROWS` | `100000` | Default per-user row limit |
| `SYNC_SUPPORTED_VERSIONS` | `1.0` | Accepted `MOVA-Sync-Version` values (others → 406) |
| `SYNC_MAX_UPLOAD_BYTES` | `4194304` | Upload body cap (spec §3: 4 MiB) |
| `MOVA_MAIL_ENABLED` | `false` | Send transactional mail via SMTP; `false` logs codes/links instead |
| `MAIL_HOST` / `MAIL_PORT` | — / `587` | SMTP relay host and port (STARTTLS) |
| `MAIL_USERNAME` / `MAIL_PASSWORD` | *(empty)* | SMTP credentials |
| `MOVA_MAIL_FROM` | `MOVA <no-reply@mova.local>` | From header for outbound mail |
| `MOVA_PUBLIC_BASE_URL` | `http://localhost:8080` | Public origin used in verify/reset links |
| `VERIFY_CODE_TTL_MINUTES` | `10` | Verification code/link lifetime |
| `VERIFY_RESEND_COOLDOWN_SECONDS` | `60` | Minimum gap between resends per account |
| `VERIFY_MAX_DAILY_EMAILS` | `5` | Max verification mails per account per day |
| `VERIFY_MAX_ATTEMPTS` | `5` | Wrong-code tries before the code is burned |

### Docker

```bash
docker build -t mova-server .
docker run -p 8080:8080 \
  -e DB_URL=jdbc:postgresql://host.docker.internal:5432/mova \
  -e DB_USERNAME=mova \
  -e DB_PASSWORD=mova \
  -e JWT_SECRET=your-256-bit-secret \
  mova-server
```

## API reference

### Auth

| Method | Path | Body | Description |
|---|---|---|---|
| `POST` | `/api/v1/auth/register` | `{email, password, displayName?, acceptedTermsVersion, acceptedPrivacyVersion, ageAttested}` | Create account (consent fields required — GDPR Art 9) |
| `POST` | `/api/v1/auth/login` | `{email, password}` | Login with email+password |
| `POST` | `/api/v1/auth/oauth` | `{provider, idToken, email, acceptedTermsVersion?, acceptedPrivacyVersion?, ageAttested?}` | Login/register via Google/Apple (consent fields required only when creating the account) |
| `POST` | `/api/v1/auth/refresh` | `{refreshToken}` | Rotate tokens; old refresh revoked |
| `POST` | `/api/v1/auth/logout` | `{refreshToken}` | Revoke refresh token |
| `POST` | `/api/v1/auth/change-password` | `{currentPassword, newPassword}` | Change password (auth'd); revokes all sessions |
| `POST` | `/api/v1/auth/password/forgot` | `{email}` | Email a reset link (`/reset-password.html?token=…`, 15-min JWT) — always 204 |
| `POST` | `/api/v1/auth/password/reset` | `{resetToken, newPassword}` | Reset password; revokes all sessions; marks email verified (mailbox control proven) |
| `POST` | `/api/v1/auth/email/verify` | `{email, code}` | Verify email with the 6-digit code → 204; invalid/expired → 400 |
| `GET` | `/api/v1/auth/email/confirm?token=…` | — | Verify via link; 302 → `/verify-email.html?status=success|invalid` |
| `POST` | `/api/v1/auth/email/resend` | `{email}` | Resend code+link (60s cooldown, 5/day); always 204 |
| `DELETE` | `/api/v1/account` | — | GDPR Art. 17 soft-delete (auth'd) |

All auth endpoints return `{userId, email, displayName, accessToken, refreshToken, emailVerified}`.
`emailVerified` is `false` for password-registered accounts until the code/link
is confirmed; OAuth accounts are verified when the provider's signed ID token
asserts the email.
Authentication failures return `401` so clients can distinguish them from `400`
request-validation errors (docs/SYNC_PROTOCOL.md §1.2).

### Sync

All sync endpoints require `Authorization: Bearer <accessToken>` and accept the
`MOVA-Sync-Version` protocol header (`MOVA-Sync-Version` is honoured as an alias;
an unsupported version fails `406` before health data is read).

| Method | Path | Params/Body | Description |
|---|---|---|---|
| `POST` | `/api/v1/sync/upload` | `{table, rows: [{...}], window?}` | Batch upsert rows for one table; optional `window` for mutable-stream reconcile |
| `GET` | `/api/v1/sync/pull` | `?table=&since=&limit=` | Pull rows updated since timestamp |
| `GET` | `/api/v1/sync/status` | — | Per-table `{table, lastUpdatedAt, count}` |

### Syncable tables (30)

**Device registry:** `device`, `paired_device`, `day_ownership`

**Decoded streams:** `hr_sample`, `rr_interval`, `event`, `battery`,
`spo2_sample`, `skin_temp_sample`, `resp_sample`, `gravity_sample`,
`step_sample`, `ppg_hr_sample`, `sleep_state_sample`

**Raw outbox:** `raw_batch`

**Bookkeeping:** `cursors`

**Metric caches:** `sleep_session`, `daily_metric`, `journal`, `workout`,
`apple_daily`, `apple_step_hour`, `metric_series`

**Lab Book:** `lab_marker`

**Live Sessions:** `live_session`

**Tombstones (Android-only):** `dismissed_workout`, `dismissed_sleep`

**Raw/telemetry streams:** `ppg_waveform_sample`, `raw_imu_sample` (retired
on-device, kept for older builds), `v18_aux_sample`

**Import / provenance:** `oura_raw` (iOS), `score_input_provenance`

**Coach:** `coach_message`

### Sync flow

1. **Upload:** Client reads from local SQLite/Room, sends batches of rows
   keyed by column name. The server upserts using `ON CONFLICT (user_id, <natural key>) DO UPDATE`.
   `server_updated_at` is set server-side on every upsert.

2. **Pull:** Client calls `/pull?table=hr_sample&since=<lastServerUpdatedAt>`.
   Server returns rows with `server_updated_at > since`, ordered ascending.
   Client tracks `upTo` from the response as the next `since`.

3. **Status:** Client calls `/status` to get per-table row counts and
   `lastUpdatedAt` highwater marks for a quick "what's new" check.

## Schema

The PostgreSQL schema is in `src/main/resources/db/migration/V1__init_schema.sql`.
It mirrors the on-device schema from `Packages/WhoopStore/Sources/WhoopStore/Database.swift`
(Swift) and `android/app/src/main/java/com/mova/data/Entities.kt` (Android),
with a `user_id` column added to every data table for multi-tenant isolation.

Column naming uses snake_case (PostgreSQL convention) mapping from the
camelCase SQLite column names:
- `deviceId` → `device_id`
- `startTs` → `start_ts`
- `payloadJSON` → `payload_json`
- etc.

## Tests

```bash
mvn test
```

Integration tests run against a real PostgreSQL 16 on `localhost:5432`
(see `BaseIntegrationTest` — start the `mova-pg` container first), so all
native SQL (`ON CONFLICT`, `gen_random_uuid()`, `extract(epoch...)`, RLS
policies) is verified against the actual database engine.

## Security notes

- Passwords hashed with BCrypt (cost 10)
- JWT access tokens (15 min TTL, configurable) + refresh tokens (30 day TTL,
  SHA-256 hash-stored, rotated on every refresh, reuse → 401)
- Every data table is isolated by `user_id` (FK → `user_account` with
  `ON DELETE CASCADE`) plus PostgreSQL row-level security policies (V13)
  reading the `app.current_user_id` session GUC
- Envelope encryption at rest for BYTEA payloads (per-user DEK wrapped by a
  KEK; see ADR-015)
- CORS origins are configurable (`CORS_ALLOWED_ORIGINS`) — tighten for production
- TLS should be terminated at the reverse proxy (nginx, Caddy, etc.); HSTS is
  emitted by the app

## API documentation

Interactive API docs are available via Swagger UI when the server is running:

- **Swagger UI:** `http://localhost:8080/swagger-ui.html`
- **OpenAPI JSON:** `http://localhost:8080/v3/api-docs`

All endpoints under `/api/v1/**` are documented with request/response schemas,
security schemes (JWT Bearer), and role-based access requirements.

## Operational Endpoints

### KPIs
- `GET /api/v1/admin/kpis?days=30` — DAU, MAU, signups, sync success rate, storage growth

### Alerts (Anomaly Detection)
- `GET /api/v1/admin/alerts?page=0&size=50` — paginated alerts (all roles)
- `GET /api/v1/admin/alerts/unacknowledged?limit=50` — unacknowledged alerts (all roles)
- `POST /api/v1/admin/alerts/{id}/acknowledge` — acknowledge alert (SUPER_ADMIN, COMPLIANCE_OFFICER)
- `POST /api/v1/admin/alerts/detect` — trigger detection on-demand (SUPER_ADMIN)

### Compliance
- `GET /api/v1/admin/compliance/reports/{framework}?days=30` — GDPR/HIPAA/SOC2/CCPA report (SUPER_ADMIN, COMPLIANCE_OFFICER, READ_ONLY_AUDITOR)
- `GET /api/v1/admin/compliance/audit-log/export?days=30` — audit log CSV export (SUPER_ADMIN, COMPLIANCE_OFFICER, READ_ONLY_AUDITOR)

### Quotas
- Enforced automatically on `POST /api/v1/sync/upload` — returns HTTP 413 if exceeded
- Configurable via `mova.sync.quota-enabled` and `mova.sync.default-quota-rows`

### Observability
- `GET /actuator/health` — health check (public)
- `GET /actuator/prometheus` — Prometheus metrics (public)
- `GET /actuator/metrics` — Micrometer metrics (public)
- Every response includes `X-Request-Id` header for log correlation
