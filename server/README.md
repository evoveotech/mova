# NOOP Cloud Server

Java Spring Boot backend that provides per-user cloud storage for all NOOP data.
This is a deliberate product pivot from NOOP's original offline-only stance —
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
docker run -d --name noop-pg \
  -e POSTGRES_DB=noop \
  -e POSTGRES_USER=noop \
  -e POSTGRES_PASSWORD=noop \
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
| `DB_URL` | `jdbc:postgresql://localhost:5432/noop` | PostgreSQL JDBC URL |
| `DB_USERNAME` | `noop` | DB username |
| `DB_PASSWORD` | `noop` | DB password |
| `JWT_SECRET` | *(change me)* | HMAC-SHA256 key (min 256 bits) |
| `GOOGLE_CLIENT_ID` | *(empty)* | Google OAuth2 client ID |
| `GOOGLE_CLIENT_SECRET` | *(empty)* | Google OAuth2 client secret |
| `APPLE_CLIENT_ID` | *(empty)* | Apple Sign In client ID |
| `APPLE_CLIENT_SECRET` | *(empty)* | Apple Sign In client secret |

### Docker

```bash
docker build -t noop-server .
docker run -p 8080:8080 \
  -e DB_URL=jdbc:postgresql://host.docker.internal:5432/noop \
  -e DB_USERNAME=noop \
  -e DB_PASSWORD=noop \
  -e JWT_SECRET=your-256-bit-secret \
  noop-server
```

## API reference

### Auth

| Method | Path | Body | Description |
|---|---|---|---|
| `POST` | `/api/v1/auth/register` | `{email, password, displayName?}` | Create account |
| `POST` | `/api/v1/auth/login` | `{email, password}` | Login with email+password |
| `POST` | `/api/v1/auth/oauth` | `{provider, idToken, email}` | Login/register via Google/Apple |
| `POST` | `/api/v1/auth/refresh` | `{refreshToken}` | Refresh access token |

All auth endpoints return `{userId, email, displayName, accessToken, refreshToken}`.

### Sync

All sync endpoints require `Authorization: Bearer <accessToken>`.

| Method | Path | Params/Body | Description |
|---|---|---|---|
| `POST` | `/api/v1/sync/upload` | `{table, rows: [{...}]}` | Batch upsert rows for one table |
| `GET` | `/api/v1/sync/pull` | `?table=&since=&limit=` | Pull rows updated since timestamp |
| `GET` | `/api/v1/sync/status` | — | Per-table row count + last updated |

### Syncable tables (26)

**Device registry:** `device`, `paired_device`, `day_ownership`

**Decoded streams:** `hr_sample`, `rr_interval`, `event`, `battery`,
`spo2_sample`, `skin_temp_sample`, `resp_sample`, `gravity_sample`,
`step_sample`, `ppg_hr_sample`, `sleep_state_sample`

**Raw outbox:** `raw_batch`

**Bookkeeping:** `cursors`

**Metric caches:** `sleep_session`, `daily_metric`, `journal`, `workout`,
`apple_daily`, `metric_series`

**Lab Book:** `lab_marker`

**Live Sessions:** `live_session`

**Tombstones (Android-only):** `dismissed_workout`, `dismissed_sleep`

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
(Swift) and `android/app/src/main/java/com/noop/data/Entities.kt` (Android),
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

Integration tests use Testcontainers with a real PostgreSQL 16 container,
so all native SQL (`ON CONFLICT`, `gen_random_uuid()`, `extract(epoch...)`)
is tested against the actual database engine.

## Security notes

- Passwords hashed with BCrypt (cost 10)
- JWT access tokens (60 min TTL) + refresh tokens (30 day TTL, hash-stored, revocable)
- Every data table is isolated by `user_id` (FK → `user_account` with `ON DELETE CASCADE`)
- CORS enabled for all origins (tighten for production)
- TLS should be terminated at the reverse proxy (nginx, Caddy, etc.)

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
- Configurable via `noop.sync.quota-enabled` and `noop.sync.default-quota-rows`

### Observability
- `GET /actuator/health` — health check (public)
- `GET /actuator/prometheus` — Prometheus metrics (public)
- `GET /actuator/metrics` — Micrometer metrics (public)
- Every response includes `X-Request-Id` header for log correlation
