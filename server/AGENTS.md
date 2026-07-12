# AGENTS.md — NOOP Server (local fork)

## Context
The `server/` directory is a **local fork extension** of the NOOP project. The upstream NOOP project
is strictly offline/on-device (no server, no account, no cloud sync) — see `../CLAUDE.md`. Work in
`server/` is NOT for upstream PRs.

## What the server is
A Spring Boot 3.3.5 + PostgreSQL 16 backend that provides:
- **Cloud sync** for the NOOP mobile apps (Android Room + iOS GRDB) — 27 syncable tables
- **Admin management system** — per-admin JWT auth, RBAC, audit logging, user lifecycle management
- **Enterprise admin dashboard** — web UI at `/dashboard.html` with login at `/admin-login.html`

## Build & Run
```powershell
# PostgreSQL must be running (Docker container `noop-pg` on port 5432)
docker start noop-pg

# Start the server (port 8080)
cd server
$env:ADMIN_BOOTSTRAP_EMAIL="admin@noop.app"
$env:ADMIN_BOOTSTRAP_PASSWORD="admin123"
$env:FLYWAY_VALIDATE="false"   # only needed if migrations were edited after initial run
mvn spring-boot:run

# Compile only (faster)
mvn compile
```

## Admin Accounts
- **Bootstrap super-admin**: `admin@noop.app` / `admin123` (created on startup via env vars)
- **Test admin (owner)**: `hardik.mangukiya.003@gmail.com` / `Test@123` (SUPER_ADMIN)
- Additional admins can be created from the dashboard's "Admins" tab or via `POST /api/v1/admin/manage`

## Roles
- `SUPER_ADMIN` — full access (create admins, delete users, everything)
- `COMPLIANCE_OFFICER` — GDPR/HIPAA compliance, data export, audit log access
- `SUPPORT_AGENT` — user management (suspend/unsuspend/reset password)
- `READ_ONLY_AUDITOR` — view-only access to dashboard and audit log

## Key Endpoints
- `POST /api/v1/admin/auth/login` — admin login (returns JWT)
- `GET  /api/v1/admin/auth/me` — current admin info
- `GET  /api/v1/admin/dashboard` — stats + table summaries + recent users
- `GET  /api/v1/admin/users` — list users
- `GET  /api/v1/admin/users/{id}/detail` — user detail with status
- `POST /api/v1/admin/users/{id}/suspend` — suspend user (body: `{"reason":"..."}`)
- `POST /api/v1/admin/users/{id}/ban` — ban user
- `POST /api/v1/admin/users/{id}/unsuspend` — restore user
- `POST /api/v1/admin/users/{id}/delete` — soft delete (GDPR Art 17, anonymizes PII)
- `DELETE /api/v1/admin/users/{id}` — hard delete (permanent, requires soft-delete first)
- `POST /api/v1/admin/users/{id}/revoke-sessions` — revoke all refresh tokens
- `POST /api/v1/admin/users/{id}/reset-password` — reset password (body: `{"newPassword":"..."}`)
- `GET  /api/v1/admin/users/{id}/export` — data export as JSON (GDPR Art 20)
- `GET  /api/v1/admin/users/{id}/export/download` — download export as .json file
- `GET  /api/v1/admin/audit` — paginated audit log (params: `page`, `size`, `action`, `actorId`)
- `GET  /api/v1/admin/manage` — list all admin accounts
- `POST /api/v1/admin/manage` — create admin (body: `{"email","password","displayName","role"}`)
- `POST /api/v1/admin/manage/{id}/deactivate` — disable admin
- `POST /api/v1/admin/manage/{id}/reactivate` — re-enable admin

## User Data Chart Endpoints (Phase 8)
All under `/api/v1/admin/users/{userId}/charts` — read-only, audit-logged:
- `GET /charts/daily-metrics?days=30` — daily metric time series (recovery, strain, HRV, RHR, sleep stages, steps, SpO₂, resp, temp). Aggregated by day across multiple devices (AVG for scores, SUM for additive metrics).
- `GET /charts/hr?date=YYYY-MM-DD` — 24h heart rate in 5-min buckets (avg/min/max bpm). If no date, uses latest day with HR data.
- `GET /charts/hr-dates` — list of days that have HR data (for day picker dropdown)
- `GET /charts/sleep-sessions?limit=30` — recent sleep sessions with stages_json for hypnogram
- `GET /charts/workouts?limit=20` — recent workouts with HR zones
- `GET /charts/workouts/{startTs}/hr?endTs=...` — workout HR curve in 1-min buckets
- `GET /charts/recovery-heatmap?days=365` — daily recovery scores for year heatmap (aggregated by day)

## Database Migrations
- `V1__init_schema.sql` — base schema (27 syncable tables + user_account + auth tables)
- `V2__oauth_connections.sql` — OAuth connections
- `V3__admin_rbac_audit.sql` — admin_account, admin_role, admin_role_assignment, audit_log, user status columns, materialized views
- `V4__schema_parity_and_user_status.sql` — rr_interval.seq, oura_raw table, user status indexes

## Schema Parity (Mobile vs Backend)
The backend mirrors the mobile app SQLite schemas (Android Room + Swift GRDB).
All 27 syncable tables match. V4 migration fixed:
- `rr_interval.seq` — tiebreaker for equal R-R intervals (both platforms have it)
- `oura_raw` — Swift-only Oura ring import table (added for iOS user sync)

## Architecture
- **Auth**: Per-admin JWT (`AdminJwtService`), `AdminJwtAuthFilter` — separate from user JWT
- **Audit**: `AuditLogService` with async + sync logging, `REQUIRES_NEW` propagation, DELETE-only trigger on `audit_log` table for tamper-evidence
- **N+1 fix**: Materialized views `user_data_stats` and `global_table_stats` replace per-user-per-table COUNT queries
- **Sync**: Generic batch-upsert via `TableRegistry` (no per-table entity classes) — `POST /api/v1/sync/upload`, `GET /api/v1/sync/pull`

## Remaining Phases
- Phase 3: RBAC enforcement (`@PreAuthorize` on endpoints based on role)
- Phase 4: Operational KPIs (DAU/MAU, signups, sync success, storage growth) + per-user quotas
- Phase 5: Anomaly detection + alerting
- Phase 6: Compliance reports (GDPR/HIPAA/SOC2/CCPA) + audit log CSV export

## Dashboard Charts (Phase 8)
The user modal in `dashboard.html` has a "📊 Charts" tab (first tab) that shows visualizations mirroring the mobile app:
- **Score rings**: Recovery, Strain, Sleep, HRV, Resting HR (latest day)
- **Metric tiles**: Steps, SpO₂, Resp, Skin Temp, Deep/REM sleep, Efficiency, Active kcal
- **Recovery & Strain trend** (line chart, 7D/30D/90D/1Y selectable)
- **HRV trend**, **Resting HR trend** (line charts)
- **Sleep duration** (line chart, hours), **Sleep stages** (stacked bar: Deep/REM/Light)
- **Steps** (bar chart), **SpO₂ & Respiratory Rate** (dual-axis line)
- **Recovery heatmap** (GitHub-style 53-week grid, green=high/red=low)
- **24-hour HR** (line chart with avg/min/max, day picker dropdown)
- **Sleep sessions table** + latest hypnogram visualization
- **Workouts list** + workout HR curve (click a workout to load its HR chart)

Uses Chart.js 4.4.1 from CDN. All chart data endpoints aggregate across multiple devices per user.
