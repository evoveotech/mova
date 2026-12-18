# AGENTS.md — MOVA Server

## Context
The `server/` directory is Evoveo Tech's opt-in hosted backend for MOVA, distributed under the
repo's PolyForm NC terms. The mobile app is local-first: it works fully offline with no
account, and signing in enables hosted sync to this backend — see `../CLAUDE.md`.

## Repo hygiene warning
`.gitignore` used to contain a bare `Mova/` pattern (meant for the `server/Mova/` data
dir) which also matched `com/mova/` package directories case-insensitively — any NEW
source file created under a `mova/` package was silently never committed (13+ files
including AccountController, TableValidator, QuotaService, the whole security/ and
sync/filter/ trees). It is now anchored as `/Mova/` — the untracked files surface as
`??` and need a one-time `git add` to be committed.

## What the server is
A Spring Boot 3.3.5 + PostgreSQL 16 backend that provides:
- **Cloud sync** for the MOVA mobile apps (Android Room + iOS GRDB) — 27 syncable tables
- **Admin management system** — per-admin JWT auth, RBAC, audit logging, user lifecycle management
- **Enterprise admin dashboard** — web UI at `/dashboard.html` with login at `/admin-login.html`

## Build & Run
```powershell
# PostgreSQL must be running (Docker container `mova-pg` on port 5432)
docker start mova-pg

# Start the server (port 8080)
cd server
$env:ADMIN_BOOTSTRAP_EMAIL="<your-admin-email>"
$env:ADMIN_BOOTSTRAP_PASSWORD="<your-strong-password>"
$env:JWT_SECRET="<your-256-bit-secret>"
$env:FLYWAY_VALIDATE="false"   # only needed if migrations were edited after initial run
mvn spring-boot:run

# Compile only (faster)
mvn compile
```

## Admin Accounts
- **Bootstrap super-admin**: created on startup via `ADMIN_BOOTSTRAP_EMAIL` and `ADMIN_BOOTSTRAP_PASSWORD` env vars
- Additional admins can be created from the dashboard's "Admins" tab or via `POST /api/v1/admin/manage`
- **Do not commit credentials to the repository.** Set them via environment variables only.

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
All 39 syncable tables match (33 app tables + raw_imu_sample retained for older builds + auth/admin tables are separate). Parity is currently at **iOS GRDB v48 / Android Room v42**.
- `rr_interval.seq` — tiebreaker for equal R-R intervals (both platforms have it)
- `oura_raw` — Swift-only Oura ring import table (added for iOS user sync)

## Architecture
- **Auth**: Per-admin JWT (`AdminJwtService`), `AdminJwtAuthFilter` — separate from user JWT
- **Audit**: `AuditLogService` with async + sync logging, `REQUIRES_NEW` propagation, DELETE-only trigger on `audit_log` table for tamper-evidence
- **N+1 fix**: Materialized views `user_data_stats` and `global_table_stats` replace per-user-per-table COUNT queries
- **Sync**: Generic batch-upsert via `TableRegistry` (no per-table entity classes) — `POST /api/v1/sync/upload`, `GET /api/v1/sync/pull`
- **RBAC**: `@PreAuthorize` on all admin endpoints with 4 roles (SUPER_ADMIN, COMPLIANCE_OFFICER, SUPPORT_AGENT, READ_ONLY_AUDITOR)
- **KPIs**: `KpiService` computing DAU/MAU, signups, sync success rate, storage growth (V6 migration)
- **Quotas**: `QuotaService` enforcing per-user row limits before uploads (V7 migration)
- **Anomaly Detection**: `AnomalyDetectionService` with scheduled checks for sync failures, upload volume, quota breaches, signup spikes (V8 migration)
- **Compliance**: `ComplianceReportService` generating GDPR/HIPAA/SOC2/CCPA reports + audit log CSV export
- **Observability**: `RequestTracingFilter` with MDC, structured JSON logging (logback-spring.xml), `AdminMetrics` custom Micrometer counters
- **API Docs**: Swagger UI at `/swagger-ui.html`, OpenAPI JSON at `/v3/api-docs`

## Completed Milestones
- **M0**: Critical Security Hardening — CORS, HSTS, CSP headers, BCrypt, tamper-evident audit log
- **M1**: RBAC Enforcement — `@PreAuthorize` on all admin endpoints, 24 integration tests
- **M2**: Operational KPIs — DAU/MAU, signups, sync success, storage growth (V6 migration)
- **M3**: Per-user Storage Quotas — `QuotaService` with row-count enforcement (V7 migration)
- **M4**: Anomaly Detection + Alerting — scheduled detection, alert log, admin endpoints (V8 migration)
- **M5**: Compliance Reports — GDPR/HIPAA/SOC2/CCPA + audit log CSV export
- **M6**: API Documentation — springdoc-openapi with Swagger UI
- **M7**: Observability — request tracing, structured logging, custom admin metrics
- **M8**: CI/CD Pipeline — GitHub Actions with PostgreSQL service, Docker push to GHCR
- **M9**: Docker Deployment Hardening — non-root user, health checks, JVM tuning, docker-compose.yml

## Database Migrations
- `V1__init_schema.sql` — base schema (27 syncable tables + user_account + auth tables)
- `V2__oauth_connections.sql` — OAuth connections
- `V3__admin_rbac_audit.sql` — admin_account, admin_role, admin_role_assignment, audit_log, user status columns, materialized views
- `V4__schema_parity_and_user_status.sql` — rr_interval.seq, oura_raw table, user status indexes
- `V5__admin_roles.sql` — admin role assignment table
- `V6__operational_kpis.sql` — daily_user_activity, sync_operation_log, materialized views for KPIs
- `V7__user_quotas.sql` — user_quota table with per-user row limits
- `V8__anomaly_alerts.sql` — alert_log table for anomaly detection
- `V9__sync_parity_fixes.sql` — ppg_waveform_sample table, rr_interval dedup index
- `V10__schema_parity.sql` — mobile parity to iOS v29-v35: score_input_provenance, raw_imu_sample, v18_aux_sample + 10 columns
- `V11__rr_interval_pk_fix.sql` — PK rebuilt to (user_id, device_id, ts, rr_ms, seq)
- `V12__envelope_encryption_keys.sql` — per-user DEK storage for at-rest envelope encryption (ADR-015)
- `V13__row_level_security.sql` — RLS tenant policies + `mova_app` role (ADR-016)
- `V14__mobile_schema_parity_v36_v45.sql` — mobile parity to iOS v36-v45 / Room v39: daily_metric avg_sdnn+skin_temp_c+sleep_hr_only, ppg_waveform_sample burst_index+base_code, apple_step_hour + coach_message tables, RLS, MV refresh
- `V15__mobile_schema_parity_v46_v48.sql` — mobile parity to iOS v46-v48 / Room v42: 5 lift-log tables (lift_exercise, lift_program, lift_program_item, lift_session, lift_set) + ecg_waveform_sample, mobile-mirrored indexes, RLS, MV refresh. (iOS v47 / Room 40→41 was data-only — no schema change.)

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
