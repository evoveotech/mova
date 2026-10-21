# ADR-007: Milestone 3 — Per-user Storage Quotas

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M3 — Per-user Storage Quotas

## Context

Without storage quotas, a single user could upload unlimited data, potentially exhausting database storage. The server needs configurable per-user row limits to prevent abuse and manage costs.

## Decision

### Database (V7 migration)
- **`user_quota`** table: one row per user with `max_rows`, `max_tables`, `enforced` flag
- Default quota: 100,000 rows (configurable via `mova.sync.default-quota-rows`)
- If no explicit quota row exists for a user, the default applies

### QuotaService
- `checkQuota(userId, additionalRows)` — called before every upload, throws `QuotaExceededException` if exceeded
- `getCurrentRowCount(userId)` — direct COUNT across all 27 syncable tables (not MV-based, for real-time accuracy)
- `getMaxRows(userId)` — checks `user_quota` table, falls back to default
- `setQuota(userId, maxRows, enforced)` — admin-facing setter
- `getQuotaStatus(userId)` — returns current/max/usagePercent/exceeded

### SyncService Integration
- `quotaService.checkQuota()` called after validation, before batch upsert
- `QuotaExceededException` handled by `GlobalExceptionHandler` → HTTP 413 (Payload Too Large)

### Configuration
- `mova.sync.quota-enabled` (default: `false`) — feature flag for gradual rollout
- `mova.sync.default-quota-rows` (default: `100000`) — default row limit

### Error Response
```json
{
  "error": "QUOTA_EXCEEDED",
  "message": "Storage quota exceeded: current=3, requested=3, max=5"
}
```

## Consequences

### Positive
- Prevents storage abuse at the application layer
- Configurable per-user (some users can have higher limits)
- Feature-flagged — can be enabled/disabled without code changes
- Real-time enforcement (not MV-dependent)

### Negative
- `getCurrentRowCount` executes 27 COUNT queries per upload check — adds ~5-10ms latency
- Could be optimized with a cached counter or trigger-based running total in the future
- Quota is row-count based, not byte-based — a rough proxy for actual storage

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `QuotaEnforcementTest` | 4 | Integration |
| **Total (cumulative)** | **76** | |

## Files Changed

**New:**
- `src/main/resources/db/migration/V7__user_quotas.sql`
- `src/main/java/.../sync/service/QuotaService.java`
- `src/test/java/.../sync/QuotaEnforcementTest.java`

**Modified:**
- `src/main/java/.../sync/service/SyncService.java` — quota check before upload
- `src/main/java/.../common/exception/GlobalExceptionHandler.java` — 413 handler
- `src/main/resources/application.yml` — quota config properties
- `src/test/resources/application.yml` — quota config for tests
