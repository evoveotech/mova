-- ============================================================================
-- V13: Row-level security (defense-in-depth per-user isolation).
--     The application already filters every query by user_id; these RLS
--     policies are a second layer that the database enforces independently.
--     A policy reads the session GUC `app.current_user_id` (set per request by
--     the app via `SET app.current_user_id = '<uuid>'`) and allows a row only
--     when `row.user_id = app.current_user_id`. If the GUC is unset/empty, no
--     rows are visible — a misconfigured query that forgets the user_id filter
--     returns nothing rather than leaking other users' data.
--
--     See ADR-016. Auth/admin bookkeeping tables (user_account, refresh_token,
--     admin_*, audit_log, user_encryption_key) are excluded: they are accessed
--     by the auth/admin paths, not the per-user sync path.
-- ============================================================================

-- Helper function: resolve the current tenant user id from the session GUC.
-- Returns NULL when unset/empty, which makes all RLS policies deny by default.
CREATE OR REPLACE FUNCTION app_current_user_id() RETURNS UUID AS $$
BEGIN
    BEGIN
        RETURN NULLIF(current_setting('app.current_user_id', true), '')::uuid;
    EXCEPTION WHEN invalid_text_representation OR undefined_object THEN
        RETURN NULL;
    END;
END;
$$ LANGUAGE plpgsql IMMUTABLE;

-- Application role: a non-superuser role that the app uses to connect. RLS
-- applies to this role (superusers bypass RLS, so the bootstrap/migration
-- role must NOT be used for app queries in production). This role is granted
-- DML on all per-user tables; RLS policies then restrict which rows are visible.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'noop_app') THEN
        CREATE ROLE noop_app NOLOGIN NOBYPASSRLS;
    END IF;
END;
$$;
GRANT USAGE ON SCHEMA public TO noop_app;

-- Apply RLS to every per-user data table. Each table has a `user_id` column.
DO $$
DECLARE
    t TEXT;
    data_tables TEXT[] := ARRAY[
        'device', 'hr_sample', 'rr_interval', 'event', 'battery',
        'spo2_sample', 'skin_temp_sample', 'resp_sample', 'gravity_sample',
        'step_sample', 'ppg_hr_sample', 'sleep_state_sample', 'raw_batch',
        'cursors', 'sleep_session', 'daily_metric', 'journal', 'workout',
        'apple_daily', 'metric_series', 'paired_device', 'day_ownership',
        'lab_marker', 'live_session', 'dismissed_workout', 'dismissed_sleep',
        'sync_cursor', 'oura_raw', 'ppg_waveform_sample', 'score_input_provenance',
        'raw_imu_sample', 'v18_aux_sample'
    ];
BEGIN
    FOREACH t IN ARRAY data_tables LOOP
        IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name = t) THEN
            EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
            -- Enforce RLS even for table owners (defense-in-depth).
            EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
            -- Permissive policy: a row is visible/modifiable only when its
            -- user_id matches the session's current tenant.
            EXECUTE format($f$
                CREATE POLICY %1$I_tenant_isolation ON %1$I
                FOR ALL
                USING (user_id = app_current_user_id())
                WITH CHECK (user_id = app_current_user_id())
            $f$, t);
            -- Grant DML to the app role; RLS policies restrict which rows.
            EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON %I TO noop_app', t);
        END IF;
    END LOOP;
END;
$$;
