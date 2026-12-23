# ADR-016: Row-level security for per-user isolation

**Status:** Accepted — 2026-09-10
**Context:** [`docs/SCOPE.md`](../../SCOPE.md) §"Hosted backend", [`docs/SYNC_PROTOCOL.md`](../../SYNC_PROTOCOL.md) §8

## Context

The hosted backend stores biometric data for multiple opt-in users. The
application already filters every query by `user_id` (composite primary keys
include `user_id`), which is the primary isolation boundary. The accepted scope
requires defense-in-depth: a second, database-enforced isolation layer so that a
bug in the application layer (a missing `WHERE user_id = ?`) cannot leak another
user's data.

## Decision

Enable PostgreSQL **row-level security (RLS)** on every per-user data table
(V13 migration) as a defense-in-depth second layer beyond the application's
`user_id` filter.

### Mechanism

- A session GUC `app.current_user_id` (UUID) identifies the current tenant.
- `TenantContextFilter` (Spring Security filter, runs after `JwtAuthFilter`) sets
  a `ThreadLocal` from the authenticated user id.
- `TenantAwareDataSource` (wraps the HikariCP `DataSource`, `@Primary`) sets
  `SET app.current_user_id = '<uuid>'` on every borrowed connection from the
  `ThreadLocal`. When no tenant is set (Flyway, health checks), the GUC is empty.
- RLS policies: `USING (user_id = app_current_user_id())` and
  `WITH CHECK (user_id = app_current_user_id())`. Empty GUC → `app_current_user_id()`
  returns NULL → no rows match → **deny by default**.
- `FORCE ROW LEVEL SECURITY` is set on every table so even the table owner is
  subject to RLS.
- A non-superuser role `mova_app` (NOBYPASSRLS) is created for the app to connect
  as in production. Superusers bypass RLS, so the bootstrap/migration role must
  NOT be used for app queries.

### What is protected

All 32 per-user data tables (device, hr_sample, rr_interval, event, battery,
spo2_sample, skin_temp_sample, resp_sample, gravity_sample, step_sample,
ppg_hr_sample, sleep_state_sample, raw_batch, cursors, sleep_session,
daily_metric, journal, workout, apple_daily, metric_series, paired_device,
day_ownership, lab_marker, live_session, dismissed_workout, dismissed_sleep,
sync_cursor, oura_raw, ppg_waveform_sample, score_input_provenance,
raw_imu_sample, v18_aux_sample).

### What is excluded

Auth/admin bookkeeping tables (`user_account`, `refresh_token`, `oauth_connection`,
`admin_*`, `audit_log`, `user_encryption_key`) — these are accessed by the
auth/admin paths, not the per-user sync path. `user_encryption_key` is keyed by
`user_id` and accessed by the `EnvelopeEncryptionService` which filters by the
authenticated user.

## Consequences

- A query that forgets `WHERE user_id = ?` returns 0 rows (not another user's
  data) — the safe default.
- An insert that assigns a row to a different user is rejected by `WITH CHECK`.
- Every `getConnection()` incurs one `SET` statement (negligible overhead).
- Production must connect as `mova_app` (non-superuser), not the
  bootstrap/migration role. The deployment config must reflect this.

## Verification

`RowLevelSecurityTest` proves:
1. With no tenant GUC, RLS denies all rows (0 returned).
2. With tenant = user A, only user A's rows are visible (user B's are invisible).
3. `WITH CHECK` rejects an insert that assigns a row to a different user.

22/22 tests pass against real PostgreSQL.
