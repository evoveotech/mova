# Validating MOVA history processing on iPhone

Build 458, iPhone 16 Pro Max, iOS 27.3: Activity Monitor recorded 4.95 CPU-seconds
for MOVA over 15.93 seconds of valid samples (31.1% of one core, peak 46.2%).
Footprint ranged from about 180 to 196 MiB. The device was charging and the thermal
track was Serious throughout. This was not a controlled idle baseline. It did not
attribute the samples to scoring, views, or Bluetooth. Do not compare a cool,
unplugged candidate directly to those numbers.

The two build-458 follow-ups logged `trigger=forced newData=yes` and
`dayCache reused=9/10`, with one HR-key miss. At 15:41 the read/preparation
phase took 5,607 ms versus 1,108 ms in the day scorer; at 15:49 it took
4,101 ms versus 295 ms. These are elapsed phase times, not CPU samples.
The repeated output count of 13 nights is not evidence that every day was
recomputed, or that either historical pass could safely have been dropped.
Likewise, the old logs count 45 dashboard refreshes but not how many followed
a transaction with no changes. Report the candidate's counters rather than
assuming a saving of 45 refreshes.

## Matched runs

1. Collect a baseline before the in-place TestFlight update; then repeat on the candidate.
   Verify the build on the phone. Do not reinstall, reset the store, change accounts,
   unpair the strap, or trigger a history repair. Let each build finish first-run work.
   Record iOS version, theme/visible screen, brightness, Low Power Mode, Live HR banner,
   strap connection, sync/restore state, external power and starting thermal state.
   **Steady-state gate:** an interval only counts once the strap log shows no
   `re-score: resuming`, no `Backfill: session started`, and no `dashboard=refreshed`
   for the preceding 60 s. A resumed or owed scoring pass, an in-flight offload, a
   first-run HealthKit backfill or a DB migration is backlog work, not idle — wait it
   out or discard the interval. The 19:07 post-fix capture (~95% avg CPU) covered
   launch + reconnect + an owed 21-day rescore and measured none of these targets.
2. Start cool (Nominal) and use identical conditions. Use wireless Instruments for
   unplugged runs; USB changes both charging heat and the sync tier. Treat charging
   as a separate experiment. Stop if uncomfortable or serious thermal pressure occurs.
3. With the strap connected, record distinct intervals: Today visible and untouched;
   Home Screen; phone locked; natural offload with changed rows; caught-up offload
   with no writes. Record actual timestamps and count real transfers. No new history is
   not the same as no live HR packets. Label a missing condition rather than forcing
   it. Repeat idle intervals three times for the same duration (e.g. two minutes);
   capture an entire scoring pass separately. Keep cold-start and restore runs separate.
4. In Instruments use Activity Monitor for process CPU, idle wakeups, physical footprint,
   read/write deltas and device thermal-state intervals. Record Time Profiler separately;
   filter to **MOVA**, then separate main-thread from worker-thread stacks. Load the
   UUID-matched archive dSYM. If direct TestFlight attach is unavailable, use a short
   system-wide recording and filter locally. Use Power Profiler for energy impact where
   supported; do not convert CPU% into watts or infer energy from charging percentage.
   Use Allocations only in a separate run if settled footprint keeps growing.
5. Add the Points of Interest / signpost instrument for subsystem `com.evoveo.mova`,
   category `HistoryProcessing`. Compare `Historical scoring` and `Backfill dashboard
   refresh` intervals to **on-CPU samples**, not wall duration. Inspect stacks outside both
   intervals: SwiftUI/AttributeGraph and render work, ActivityKit/widget pushes, BLE and
   database/hosted-sync work. For a steady foreground hotspot repeat on a static tab;
   for a Lock Screen hotspot record the live banner state. Change one variable at a time.

```sh
xcrun xctrace list devices
xcrun xctrace list templates
# Use a new local output path for each run. Do not publish system-wide traces.
xcrun xctrace record --device "$UDID" --template 'Activity Monitor' \
  --all-processes --time-limit 120s --output "$RUN.trace"
xcrun xctrace export --input "$RUN.trace" --toc
```

## Decision criteria

| Case | Required evidence on the candidate |
| --- | --- |
| Empty or duplicate offload | Last-sync status advances; `dashboard=skipped-unchanged`; no refresh or score attributable to the empty transfer. |
| Changed or edited rows | A refresh follows the committed change; a fresh score or durable deferred work remains. Disconnecting after a commit must not hide it. |
| Triggers during a pass | Count `scoring=coalesced`, `trigger=coalesced`, skipped lines and actual `re-score: done` lines. Unchanged raw-only follow-ups should skip; edits and changed inputs should still score. |
| Background to foreground | Deferred scoring finishes, widgets and Today reflect the new data, and a settled debt does not keep scheduling work. |
| Idle, open and locked | Report average CPU weighted by sample duration, peak, CPU-seconds/minute, main-thread and subsystem sample shares, footprint delta, energy and time in each thermal state. Identify other busy processes without exporting their data. |
| HealthKit write-back | The `Health write-back: runs= hrSaved= hrDeleted= writeMs= skippedUnchanged=` header line counts each pass. An unchanged 48 h window costs `skippedUnchanged`; a routine offload should save only the new tail (tens of samples, not ~3k). Correlate `healthd` CPU in the same Activity Monitor window — high `healthd` coinciding with write-back runs is MOVA-driven; high `healthd` while `runs=0` is another app or system work. Watch for observer feedback: write-back saves wake the `.heartRate` observer; the 15-min coalesce gate plus `skippedUnchanged` should bound each cycle to one extra anchored read. |

Compare like-for-like rows, including variation across repeats and completed work
(changed offloads, historical passes, processed nights and refreshes per interval).
Process CPU logged during scoring includes concurrent work; signpost durations are
elapsed time. Neither is exclusive subsystem CPU. Missing samples, unavailable
energy metrics and unmatched workloads are **not measured**, not zero. A reduction
in redundant work is not evidence that all thermal pressure has been resolved.

## Phase-3 measured results (2026-12-31, iPhone 16 Pro Max, iOS 27.3, USB-charging, MOVA foreground steady state)

Trace: `/tmp/mova-phase3-idle.trace` (120 s, Activity Monitor, all processes).
Conditions: launch+rescore debt fully drained before capture; strap connected and
still draining a banked backlog, so the window contains real offloads — not pure idle.

| Metric | Before (2026-12-30, 61 s window) | After (2026-12-31, 120 s window) |
| --- | --- | --- |
| Thermal state | Serious for the whole capture | Fair for the whole capture |
| MOVA CPU | 56.1 cpu-s / 59.3 s (~95 %, launch + offload + owed rescore) | 33.6 cpu-s / 119.8 s (~28 % avg; 0.5–7 % between events, bursts to ~70–88 % during offload+rescore+hosted-sync passes) |
| healthd CPU | 105.9 cpu-s (~178 % of a core) | 0.077 cpu-s (~0.06 %) |
| MOVAWidgets | 7.8 cpu-s | instance A 0.15 cpu-s; instance B 25.6 cpu-s (open anomaly) |
| Crashes | SIGABRT every ~2 min in `SyncHttpClient.encodeUploadRequest` | zero; blob-row uploads survived two deep-sync passes |
| Dashboard refresh | n/a | 19–198 ms observed; empty tails log `dashboard=skipped-unchanged` |
| Scoring | duplicate 21-day passes on every coalesced request | `gated`/`coalesced` respected; post-offload passes score 14 nights in 3–8 s (5–16 cpu-s) |

Evidence for the HealthKit fix: the persisted written-map
(`Library/Application Support/HealthWriteback/hrWritten.v1.my-whoop.json`,
2 853 buckets covering 48 h) advanced to the newest offload timestamp each run,
and `healthd` collapsed by three orders of magnitude — the 48 h delete+rewrite
churn is gone. Process-lifetime `Health write-back:` counters only appear in the
exported log header (tap share in-app); they were not collected remotely.

Remaining contributors, ranked: (1) post-offload 14-night rescores — ~6 passes
in ~25 min ≈ 55 cpu-s, correct behaviour while the backlog drains but the largest
MOVA cost; (2) MOVAWidgets instance 25.6 cpu-s — not attributable from the strap
log, needs a widget-targeted look; (3) hosted-sync deep passes (~8 s at ~70 %).
