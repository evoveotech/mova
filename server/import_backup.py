#!/usr/bin/env python3
"""
Import MOVA backup SQLite data into the PostgreSQL backend.
Maps mobile camelCase columns to backend snake_case + adds user_id.
Uses ON CONFLICT upserts to merge with existing data.

Usage:
  python import_backup.py <sqlite_path> <user_id>
  python import_backup.py  # defaults below
"""
import sqlite3
import psycopg2
from psycopg2.extras import execute_values
import time
import sys
import os

# Defaults — overridable via command line args
SQLITE_PATH = r"C:\Users\hardi\Downloads\Mova\extracted\mova-backup.sqlite"
PG_CONN = "host=localhost port=5432 dbname=mova user=mova password=mova"
USER_ID = "aa9993e5-e414-4869-8799-5c2c48663b02"  # test@mova.app

# Override from command line
if len(sys.argv) >= 2:
    SQLITE_PATH = sys.argv[1]
if len(sys.argv) >= 3:
    USER_ID = sys.argv[2]

# Table mapping: (sqlite_table, pg_table, [(sqlite_col, pg_col), ...], conflict_cols)
# conflict_cols are the natural key columns (in PG naming) for ON CONFLICT
TABLES = [
    ("device", "device", [
        ("id", "id"), ("mac", "mac"), ("name", "name"),
        ("firstSeen", "first_seen"), ("lastSeen", "last_seen")
    ], ["id"]),

    ("pairedDevice", "paired_device", [
        ("id", "id"), ("brand", "brand"), ("model", "model"), ("nickname", "nickname"),
        ("peripheralId", "peripheral_id"), ("sourceKind", "source_kind"),
        ("capabilities", "capabilities"), ("status", "status"),
        ("addedAt", "added_at"), ("lastSeenAt", "last_seen_at")
    ], ["id"]),

    ("hrSample", "hr_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("bpm", "bpm"), ("synced", "synced")
    ], ["device_id", "ts"]),

    ("rrInterval", "rr_interval", [
        ("deviceId", "device_id"), ("ts", "ts"), ("rrMs", "rr_ms"), ("seq", "seq"),
        ("synced", "synced"), ("ord", "ord"), ("srcChannel", "src_channel"),
        ("tsSuspect", "ts_suspect")
    ], ["device_id", "ts", "rr_ms", "seq"]),

    ("event", "event", [
        ("deviceId", "device_id"), ("ts", "ts"), ("kind", "kind"),
        ("payloadJSON", "payload_json"), ("synced", "synced")
    ], ["device_id", "ts", "kind"]),

    ("battery", "battery", [
        ("deviceId", "device_id"), ("ts", "ts"), ("soc", "soc"), ("mv", "mv"),
        ("synced", "synced"), ("charging", "charging")
    ], ["device_id", "ts"]),

    ("spo2Sample", "spo2_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("red", "red"), ("ir", "ir"), ("synced", "synced")
    ], ["device_id", "ts"]),

    ("skinTempSample", "skin_temp_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("raw", "raw"), ("synced", "synced"),
        ("aux1Raw", "aux1_raw"), ("aux2Raw", "aux2_raw")
    ], ["device_id", "ts"]),

    ("respSample", "resp_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("raw", "raw"), ("synced", "synced")
    ], ["device_id", "ts"]),

    ("gravitySample", "gravity_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("x", "x"), ("y", "y"), ("z", "z"),
        ("synced", "synced"), ("dynAccel", "dyn_accel")
    ], ["device_id", "ts"]),

    ("stepSample", "step_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("counter", "counter"),
        ("activityClass", "activity_class"), ("synced", "synced")
    ], ["device_id", "ts"]),

    ("ppgHrSample", "ppg_hr_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("bpm", "bpm"), ("conf", "conf"),
        ("synced", "synced")
    ], ["device_id", "ts"]),

    ("sleepStateSample", "sleep_state_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("state", "state"),
        ("rawByte", "raw_byte")
    ], ["device_id", "ts"]),

    ("rawBatch", "raw_batch", [
        ("batchId", "batch_id"), ("deviceId", "device_id"), ("capturedAt", "captured_at"),
        ("deviceClockRef", "device_clock_ref"), ("wallClockRef", "wall_clock_ref"),
        ("startTs", "start_ts"), ("endTs", "end_ts"), ("frameCount", "frame_count"),
        ("byteSize", "byte_size"), ("framesBlob", "frames_blob"), ("syncedAt", "synced_at")
    ], ["batch_id"]),

    ("sleepSession", "sleep_session", [
        ("deviceId", "device_id"), ("startTs", "start_ts"), ("endTs", "end_ts"),
        ("efficiency", "efficiency"), ("restingHr", "resting_hr"), ("avgHrv", "avg_hrv"),
        ("stagesJSON", "stages_json"), ("userEdited", "user_edited"),
        ("startTsAdjusted", "start_ts_adjusted"), ("motionJSON", "motion_json"),
        ("sleepStateJSON", "sleep_state_json"), ("stagingSparse", "staging_sparse")
    ], ["device_id", "start_ts"]),

    ("dailyMetric", "daily_metric", [
        ("deviceId", "device_id"), ("day", "day"), ("totalSleepMin", "total_sleep_min"),
        ("efficiency", "efficiency"), ("deepMin", "deep_min"), ("remMin", "rem_min"),
        ("lightMin", "light_min"), ("disturbances", "disturbances"),
        ("restingHr", "resting_hr"), ("avgHrv", "avg_hrv"), ("recovery", "recovery"),
        ("strain", "strain"), ("exerciseCount", "exercise_count"),
        ("spo2Pct", "spo2_pct"), ("skinTempDevC", "skin_temp_dev_c"),
        ("respRateBpm", "resp_rate_bpm"), ("steps", "steps"),
        ("activeKcalEst", "active_kcal_est"), ("spo2Red", "spo2_red"),
        ("spo2Ir", "spo2_ir"), ("avgSdnn", "avg_sdnn"),
        ("skinTempC", "skin_temp_c"), ("sleepHrOnly", "sleep_hr_only")
    ], ["device_id", "day"]),

    ("journal", "journal", [
        ("deviceId", "device_id"), ("day", "day"), ("question", "question"),
        ("answeredYes", "answered_yes"), ("notes", "notes"), ("numericValue", "numeric_value")
    ], ["device_id", "day", "question"]),

    ("workout", "workout", [
        ("deviceId", "device_id"), ("startTs", "start_ts"), ("endTs", "end_ts"),
        ("sport", "sport"), ("source", "source"), ("durationS", "duration_s"),
        ("energyKcal", "energy_kcal"), ("avgHr", "avg_hr"), ("maxHr", "max_hr"),
        ("strain", "strain"), ("distanceM", "distance_m"),
        ("zonesJSON", "zones_json"), ("notes", "notes"),
        ("routePolyline", "route_polyline"), ("steps", "steps")
    ], ["device_id", "start_ts", "sport"]),

    ("appleDaily", "apple_daily", [
        ("deviceId", "device_id"), ("day", "day"), ("steps", "steps"),
        ("activeKcal", "active_kcal"), ("basalKcal", "basal_kcal"), ("vo2max", "vo2max"),
        ("avgHr", "avg_hr"), ("maxHr", "max_hr"), ("walkingHr", "walking_hr"),
        ("weightKg", "weight_kg")
    ], ["device_id", "day"]),

    ("metricSeries", "metric_series", [
        ("deviceId", "device_id"), ("day", "day"), ("key", "key"), ("value", "value")
    ], ["device_id", "day", "key"]),

    ("labMarker", "lab_marker", [
        ("id", "id"), ("deviceId", "device_id"), ("markerKey", "marker_key"),
        ("category", "category"), ("day", "day"), ("takenAt", "taken_at"),
        ("value", "value"), ("valueText", "value_text"), ("unit", "unit"),
        ("source", "source"), ("note", "note"), ("referenceText", "reference_text")
    ], ["id"]),

    ("dayOwnership", "day_ownership", [
        ("day", "day"), ("deviceId", "device_id"), ("locked", "locked")
    ], ["day"]),

    ("cursors", "cursors", [
        ("name", "name"), ("value", "value")
    ], ["name"]),

    ("liveSession", "live_session", [
        ("deviceId", "device_id"), ("startTs", "start_ts"), ("endTs", "end_ts"),
        ("chargeAtStart", "charge_at_start"), ("floorBpm", "floor_bpm"),
        ("ceilingBpm", "ceiling_bpm"), ("inBandSec", "in_band_sec"),
        ("belowSec", "below_sec"), ("aboveSec", "above_sec"),
        ("pushCount", "push_count"), ("easeCount", "ease_count"),
        ("hrSource", "hr_source")
    ], ["device_id", "start_ts"]),

    ("ppgWaveformSample", "ppg_waveform_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("samples", "samples"),
        ("burstIndex", "burst_index"), ("baseCode", "base_code")
    ], ["device_id", "ts"]),

    ("appleStepHour", "apple_step_hour", [
        ("deviceId", "device_id"), ("ts", "ts"), ("steps", "steps")
    ], ["device_id", "ts"]),

    ("coachMessage", "coach_message", [
        ("id", "id"), ("role", "role"), ("text", "text"),
        ("provider", "provider"), ("createdAt", "created_at"), ("orderIndex", "order_index")
    ], ["id"]),

    ("dismissedWorkout", "dismissed_workout", [
        ("deviceId", "device_id"), ("startTs", "start_ts"), ("endTs", "end_ts")
    ], ["device_id", "start_ts"]),

    ("dismissedSleep", "dismissed_sleep", [
        ("deviceId", "device_id"), ("startTs", "start_ts"), ("endTs", "end_ts"),
        ("managementVisible", "management_visible")
    ], ["device_id", "start_ts"]),

    ("ouraRaw", "oura_raw", [
        ("deviceId", "device_id"), ("endpoint", "endpoint"), ("documentId", "document_id"),
        ("day", "day"), ("payloadJSON", "payload_json"), ("fetchedAt", "fetched_at")
    ], ["device_id", "endpoint", "document_id"]),

    ("scoreInputProvenance", "score_input_provenance", [
        ("deviceId", "device_id"), ("day", "day"), ("key", "key"), ("sourceId", "source_id")
    ], ["device_id", "day", "key"]),

    ("rawImuSample", "raw_imu_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("samples", "samples")
    ], ["device_id", "ts"]),

    ("v18AuxSample", "v18_aux_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("fields", "fields")
    ], ["device_id", "ts"]),

    # Lift log (iOS v46 / Room 39_40) — five id-keyed tables.
    ("liftExercise", "lift_exercise", [
        ("id", "id"), ("deviceId", "device_id"), ("name", "name"),
        ("primaryMuscle", "primary_muscle"), ("secondaryMuscles", "secondary_muscles"),
        ("createdAt", "created_at"), ("lastUsedTs", "last_used_ts")
    ], ["id"]),

    ("liftProgram", "lift_program", [
        ("id", "id"), ("deviceId", "device_id"), ("name", "name"),
        ("note", "note"), ("createdAt", "created_at"), ("updatedAt", "updated_at"),
        ("archived", "archived")
    ], ["id"]),

    ("liftProgramItem", "lift_program_item", [
        ("id", "id"), ("deviceId", "device_id"), ("programId", "program_id"),
        ("ord", "ord"), ("exercise", "exercise"), ("targetSets", "target_sets"),
        ("targetRepsLow", "target_reps_low"), ("targetRepsHigh", "target_reps_high"),
        ("targetRpe", "target_rpe"), ("targetWeightKg", "target_weight_kg"),
        ("restSec", "rest_sec"), ("note", "note")
    ], ["id"]),

    ("liftSession", "lift_session", [
        ("id", "id"), ("deviceId", "device_id"), ("startTs", "start_ts"),
        ("endTs", "end_ts"), ("sport", "sport"), ("programId", "program_id"),
        ("programName", "program_name"), ("sessionRpe", "session_rpe"),
        ("note", "note")
    ], ["id"]),

    ("liftSet", "lift_set", [
        ("id", "id"), ("deviceId", "device_id"), ("sessionId", "session_id"),
        ("ord", "ord"), ("exercise", "exercise"),
        ("primaryMuscle", "primary_muscle"), ("secondaryMuscles", "secondary_muscles"),
        ("setIndex", "set_index"), ("weightKg", "weight_kg"), ("reps", "reps"),
        ("rpe", "rpe"), ("isWarmup", "is_warmup"), ("startTs", "start_ts"),
        ("endTs", "end_ts"), ("restSec", "rest_sec"), ("note", "note")
    ], ["id"]),

    # MG ECG record, verbatim inner bytes (iOS v48 / Room 41_42, #2847).
    ("ecgWaveformSample", "ecg_waveform_sample", [
        ("deviceId", "device_id"), ("ts", "ts"), ("sequence", "sequence"),
        ("record", "record")
    ], ["device_id", "ts", "sequence"]),

    # Weigh-in book (iOS v53 / Room 45_46, spec 031) — lab_marker idiom.
    ("bodyWeightEntry", "body_weight_entry", [
        ("id", "id"), ("deviceId", "device_id"), ("day", "day"),
        ("takenAt", "taken_at"), ("weightKg", "weight_kg"), ("source", "source"),
        ("note", "note"), ("waterMark", "water_mark")
    ], ["id"]),
]

BATCH_SIZE = 10000

# PG columns that are BOOLEAN type — SQLite stores them as INTEGER 0/1.
# psycopg2 doesn't auto-convert int->bool, so we convert manually.
BOOLEAN_COLS = {
    "battery": {"charging"},
    "sleep_session": {"user_edited"},
    "journal": {"answered_yes"},
    "day_ownership": {"locked"},
    "dismissed_sleep": {"management_visible"},
}

def import_table(sconn, pconn, sqlite_table, pg_table, col_map, conflict_cols):
    sqlite_cols = [c[0] for c in col_map]
    pg_cols = [c[1] for c in col_map]

    scur = sconn.cursor()

    # Older backups may predate this table (schema is additive on-device)
    scur.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (sqlite_table,))
    if scur.fetchone() is None:
        print(f"  {pg_table}: source table {sqlite_table} absent — skipping", flush=True)
        scur.close()
        return 0

    # Older backups may also predate individual columns added by later
    # migrations — drop mappings the source doesn't have rather than failing.
    scur.execute(f"PRAGMA table_info({sqlite_table})")
    available = {r[1] for r in scur.fetchall()}
    col_map = [c for c in col_map if c[0] in available]
    sqlite_cols = [c[0] for c in col_map]
    pg_cols = [c[1] for c in col_map]

    # Count rows in SQLite
    scur.execute(f"SELECT COUNT(*) FROM {sqlite_table}")
    total = scur.fetchone()[0]
    if total == 0:
        print(f"  {pg_table}: 0 rows — skipping", flush=True)
        scur.close()
        return 0

    # Check how many already exist in PG (for resume support)
    pcur = pconn.cursor()
    pcur.execute(f"SELECT COUNT(*) FROM {pg_table} WHERE user_id = %s", (USER_ID,))
    existing = pcur.fetchone()[0]
    if existing >= total:
        print(f"  {pg_table}: {existing:,} already imported (>= {total:,} source) — skipping", flush=True)
        scur.close()
        pcur.close()
        return 0
    print(f"  {pg_table}: {total:,} source rows, {existing:,} already in PG — importing {total - existing:,} remaining...", flush=True)

    # Build the ON CONFLICT clause
    conflict_target = ", ".join(conflict_cols)
    update_cols = [c for c in pg_cols if c not in conflict_cols]
    if update_cols:
        update_set = ", ".join(f"{c} = EXCLUDED.{c}" for c in update_cols)
        on_conflict = f"ON CONFLICT (user_id, {conflict_target}) DO UPDATE SET {update_set}, server_updated_at = EXCLUDED.server_updated_at"
    else:
        on_conflict = f"ON CONFLICT (user_id, {conflict_target}) DO NOTHING"

    # Build the INSERT statement (execute_values format: VALUES %s)
    all_pg_cols = ["user_id"] + pg_cols + ["server_updated_at"]
    col_list = ", ".join(all_pg_cols)
    insert_sql = f"INSERT INTO {pg_table} ({col_list}) VALUES %s {on_conflict}"

    # Read and insert in batches
    scur.execute(f"SELECT {', '.join(sqlite_cols)} FROM {sqlite_table}")

    imported = 0
    batch = []
    now_ms = int(time.time() * 1000)

    while True:
        rows = scur.fetchmany(BATCH_SIZE)
        if not rows:
            break
        for row in rows:
            # Convert SQLite row to PG row with user_id and server_updated_at
            values = list(row)
            # Convert integer 0/1 to Python bool for BOOLEAN columns
            bool_cols = BOOLEAN_COLS.get(pg_table, set())
            if bool_cols:
                for i, pg_col in enumerate(pg_cols):
                    if pg_col in bool_cols and values[i] is not None:
                        values[i] = bool(values[i])
            pg_row = [USER_ID] + values + [now_ms]
            batch.append(pg_row)

        # Execute batch using execute_values for fast bulk insert
        try:
            execute_values(pcur, insert_sql, batch, template=None)
            pconn.commit()
            imported += len(batch)
            pct = (imported / total) * 100
            print(f"    {imported:,}/{total:,} ({pct:.1f}%)", flush=True)
            batch = []
        except Exception as e:
            pconn.rollback()
            print(f"\n    ERROR on batch at row {imported}: {e}", flush=True)
            # Try row by row to find the bad row
            for r in batch:
                try:
                    pcur.execute(insert_sql, r)
                    pconn.commit()
                    imported += 1
                except Exception as e2:
                    pconn.rollback()
                    print(f"\n    Skipped bad row: {e2}", flush=True)
            batch = []

    print(f"    {imported:,}/{total:,} (100.0%) — done", flush=True)
    scur.close()
    pcur.close()
    return imported

def main():
    print(f"Opening SQLite: {SQLITE_PATH}", flush=True)
    sconn = sqlite3.connect(SQLITE_PATH)
    sconn.row_factory = sqlite3.Row

    print(f"Connecting to PostgreSQL...", flush=True)
    pconn = psycopg2.connect(PG_CONN)
    pconn.autocommit = False

    print(f"\nImporting data for user {USER_ID}\n", flush=True)

    grand_total = 0
    for sqlite_table, pg_table, col_map, conflict_cols in TABLES:
        try:
            count = import_table(sconn, pconn, sqlite_table, pg_table, col_map, conflict_cols)
            grand_total += count
        except Exception as e:
            print(f"  FAILED {pg_table}: {e}", flush=True)
            import traceback
            traceback.print_exc()
            pconn.rollback()

    print(f"\n=== Import complete: {grand_total:,} total rows imported ===")

    # Refresh materialized views
    print("Refreshing materialized views...")
    pcur = pconn.cursor()
    try:
        pcur.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY user_data_stats")
        pcur.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY global_table_stats")
        pcur.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY storage_growth")
        pconn.commit()
        print("Materialized views refreshed.")
    except Exception as e:
        pconn.rollback()
        print(f"MV refresh warning: {e}")

    sconn.close()
    pconn.close()

if __name__ == "__main__":
    main()
