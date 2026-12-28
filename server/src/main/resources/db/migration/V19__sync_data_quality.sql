-- V19: sync data-quality cleanup.
--
-- 1. daily_metric placeholder rows — the iOS HealthKit writer used to emit a
--    row for every day that had ANY HealthKit aggregate (e.g. a steps-only
--    day), producing rows where every metric column is NULL. They store
--    nothing and poison day-level aggregates; the writer now gates on at
--    least one populated metric and the upload path drops such rows, so this
--    deletes the backlog.
DELETE FROM daily_metric
WHERE total_sleep_min IS NULL AND efficiency IS NULL AND deep_min IS NULL
  AND rem_min IS NULL AND light_min IS NULL AND disturbances IS NULL
  AND resting_hr IS NULL AND avg_hrv IS NULL AND recovery IS NULL
  AND strain IS NULL AND exercise_count IS NULL AND spo2_pct IS NULL
  AND skin_temp_dev_c IS NULL AND resp_rate_bpm IS NULL AND steps IS NULL
  AND active_kcal_est IS NULL AND spo2_red IS NULL AND spo2_ir IS NULL
  AND avg_sdnn IS NULL AND skin_temp_c IS NULL AND sleep_hr_only IS NULL;

-- 2. sleep_session duplicates — the same night is stored twice when two
--    device namespaces record it (e.g. the computed "my-whoop-mova" row AND
--    the imported "apple-health" row; PK (user_id, device_id, start_ts)
--    admits both). Deletes every row that is outranked by a sibling
--    overlapping >= 50% of the shorter — the same rule the apps'
--    SleepSessionDedup and the admin read endpoint use — with the clients'
--    own rank: user-edited first, then longest, then stages present, then
--    the computed "-mova" namespace, then latest end. A row never outranks
--    itself (identical tuples are not >), so each dupe group keeps one.
DELETE FROM sleep_session s
WHERE EXISTS (
    SELECT 1 FROM sleep_session o
    WHERE o.user_id = s.user_id
      AND o.start_ts < s.end_ts AND o.end_ts > s.start_ts
      AND LEAST(o.end_ts, s.end_ts) - GREATEST(o.start_ts, s.start_ts)
          >= 0.5 * LEAST(o.end_ts - o.start_ts, s.end_ts - s.start_ts)
      AND (o.user_edited, o.end_ts - o.start_ts,
           (o.stages_json IS NOT NULL), (o.device_id LIKE '%-mova'),
           o.end_ts, o.device_id)
        > (s.user_edited, s.end_ts - s.start_ts,
           (s.stages_json IS NOT NULL), (s.device_id LIKE '%-mova'),
           s.end_ts, s.device_id)
);
