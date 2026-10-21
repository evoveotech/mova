# ADR-008: Milestone 4 — Anomaly Detection + Alerting

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M4 — Anomaly Detection + Alerting

## Context

The system needs proactive monitoring to detect unusual patterns before they become incidents. Without anomaly detection, issues like sync failure spikes, storage abuse, or rapid account creation go unnoticed until reported by users.

## Decision

### Database (V8 migration)
- **`alert_log`** table — persists detected anomalies with type, severity, user association, metadata (JSONB), and acknowledgment tracking

### AnomalyDetectionService
Scheduled service (`@Scheduled` every 5 minutes) with 4 detection rules:

1. **SYNC_FAILURE_SPIKE** — >10% failure rate in last hour (WARNING)
2. **UPLOAD_VOLUME_ANOMALY** — single user uploading >10K rows in 1 hour (WARNING)
3. **QUOTA_THRESHOLD_BREACH** — user exceeding 90% of quota (WARNING at 90%, CRITICAL at 100%)
4. **RAPID_SIGNUP_SPIKE** — >50 signups in 1 hour, potential abuse (WARNING)

### AlertController
- `GET /api/v1/admin/alerts` — paginated alerts with severity/acknowledged filters (all roles)
- `GET /api/v1/admin/alerts/unacknowledged` — unacknowledged alerts only (all roles)
- `POST /api/v1/admin/alerts/{id}/acknowledge` — acknowledge alert (SUPER_ADMIN, COMPLIANCE_OFFICER)
- `POST /api/v1/admin/alerts/detect` — trigger detection on-demand (SUPER_ADMIN only)

### Scheduling
- `@EnableScheduling` added to `MovaServerApplication`
- Detection runs every 5 minutes (configurable via `mova.anomaly.check-interval-ms`)
- Deduplication: quota threshold alerts skip if an unacknowledged alert already exists for that user

## Consequences

### Positive
- Proactive detection of system issues before user impact
- Alert acknowledgment workflow provides audit trail
- Scheduled + on-demand detection covers both real-time and manual review
- JSONB metadata allows flexible alert context

### Negative
- Scheduled detection adds DB load every 5 minutes (mitigated by short queries)
- Alert deduplication only for quota alerts — other alert types may create duplicates
- No notification channel (email/Slack) yet — alerts are dashboard-only

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `AnomalyDetectionTest` | 7 | Integration |
| **Total (cumulative)** | **83** | |

## Files Changed

**New:**
- `src/main/resources/db/migration/V8__anomaly_alerts.sql`
- `src/main/java/.../admin/service/AnomalyDetectionService.java`
- `src/main/java/.../admin/controller/AlertController.java`
- `src/test/java/.../admin/AnomalyDetectionTest.java`

**Modified:**
- `src/main/java/.../MovaServerApplication.java` — `@EnableScheduling`
