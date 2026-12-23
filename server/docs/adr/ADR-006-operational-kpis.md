# ADR-006: Milestone 2 — Operational KPIs

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M2 — Operational KPIs

## Context

The admin dashboard had basic stats (total users, total rows, per-table counts) but lacked operational KPIs needed to monitor system health: DAU/MAU, signup trends, sync success rate, and storage growth.

## Decision

### New Database Tables (V6 migration)
- **`daily_user_activity`** — one row per user per day, tracking uploads, pulls, and rows synced. Primary key `(user_id, day)` with upsert on conflict.
- **`sync_operation_log`** — lightweight per-operation log for success rate tracking. Not as detailed as `audit_log` — just enough for KPI dashboards.

### New Materialized Views
- **`daily_kpi_summary`** — per-day DAU, total uploads, pulls, rows synced. Refreshed concurrently on dashboard load.
- **`storage_growth`** — per-user storage estimate based on row count × 0.5KB average.

### KpiService
- Computes DAU (distinct users active today), MAU (distinct users active in last 30 days)
- Signup counts: today, this week, this month
- Sync success rate: last 24 hours
- Total rows synced, estimated storage in MB
- Daily KPI trends (last 30 days)
- Signup trends (last 30 days)
- Storage growth summary (total, avg, max rows per user)
- `recordSyncActivity()` called by `SyncService` on every upload/pull

### KpiController
- `GET /api/v1/admin/kpis` — returns full KPI dashboard response
- Accessible to all admin roles (read-only)

### SyncService Integration
- `SyncService` now calls `kpiService.recordSyncActivity()` after each upload and pull
- Records user ID, operation type, table name, row count, success status, duration

## Consequences

### Positive
- Real-time visibility into system health via KPI dashboard
- DAU/MAU computed from actual sync activity, not just login events
- Sync success rate enables proactive detection of issues
- Storage growth tracking helps with capacity planning
- Materialized views prevent N+1 queries on dashboard load

### Negative
- Two additional DB writes per sync operation (daily_user_activity upsert + sync_operation_log insert)
- `sync_operation_log` table grows unbounded — needs a retention policy (future milestone)
- Storage estimate (0.5KB/row) is rough — could be refined with `pg_total_relation_size`

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `KpiDashboardTest` | 3 | Integration |
| **Total (cumulative)** | **72** | |

## Files Changed

**New:**
- `src/main/resources/db/migration/V6__operational_kpis.sql`
- `src/main/java/.../admin/dto/KpiDashboardResponse.java`
- `src/main/java/.../admin/service/KpiService.java`
- `src/main/java/.../admin/controller/KpiController.java`
- `src/test/java/.../admin/KpiDashboardTest.java`

**Modified:**
- `src/main/java/.../sync/service/SyncService.java` — KPI integration on upload/pull
