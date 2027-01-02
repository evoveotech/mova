# Local performance and hosted sync: engineering assessment

Baseline: local `main` at `1740b1a53d`. This includes the feature work for
010, 035, 036 and 037-040. The initial checkout (`ab831bfc47`) has a separate
server test repair but lacks 036. Do not benchmark those heads as a before/after
pair: too many variables changed. This is a source assessment of the paths
below, not a production capacity certification or physical-device trace.

## Current architecture

```mermaid
flowchart LR
  BLE[Strap / watch] --> Ingest[Driver / collector]
  Health[HealthKit / Health Connect / imports] --> DB
  Ingest --> DB[Device SQLite: GRDB or Room]
  Ingest --> Live[Transient live HR]
  DB --> Scores[Local analytics and cached days]
  Scores --> UI[SwiftUI or Compose]
  Live --> UI
  DB <--> Worker[Optional account sync worker]
  Worker <--> API[Spring sync service]
  API <--> PG[(Postgres plaintext mirrors or E2E rows)]
  Backup[Manual movabak upload] --> Slot[Separate server backup slot]
  PG --> Read[Authorized chart projections]
  Read --> Web[Owner dashboard / scoped sharing]
```

| Area | What the implementation does | Consequence |
|---|---|---|
| 036 mobile storage | `WhoopStore.open` uses a GRDB WAL pool and busy timeout. Room/GRDB dirty-row paths have indexed drains and batched ingest work on main. | Preserve single-writer transactions. Measure reader age, WAL size and write wait during simultaneous import and chart reads before changing indices or scheduling maintenance. No routine full vacuum on startup. |
| 036 rendering and computation | `Repository`, `IntelligenceEngine`, `SleepHRChart` and `WatchLiveHR` have prior work on refresh coalescing, score inputs, chart preparation and initial watch query bounds. Live workout strain has an incremental accumulator. | Do not rewrite these paths from the older checkout. A green scorer test is not a Today, Recovery, Sleep or Strain frame-time measurement. Trace each under live HR, an import and navigation. Inspect workout and sync settings separately. |
| Background scheduling | Apple `HostedSyncScheduler` / iOS background tasks and Android `SyncWorkerScheduler` are separate from BLE. The coordinators budget light passes and bound parallel deep pulls by table. | Retain per-table failure isolation and power-aware scheduling. Trace foreground/background overlap, cancellation and OS scheduling on devices. Reducing CPU in one pass is not evidence of fewer wake-ups. |
| 010 encryption boundary | Coordinators resolve locked/unlocked state before sync; the latter can restore both pre-opt-in mirrors and newer client-encrypted rows. V24 stores a wrapped key bundle and opaque rows, but account, stream name, update time, row size and equality within a stream remain metadata. | Recovery phrase and local key storage are distinct from account login. Never add server-side decryption for charts. Verify fresh-device enrollment, loss of local key, locked retry and recovery across both OSes; do not treat a key-version field as evidence of a completed rotation drill. |
| 035 status and 037 restore | `HostedSyncStore` and `HostedSyncController` combine per-table cursors into stream status. Restore uses the same drain and a recent-first pass. | Comparing the maximum server stamp with the maximum local cursor across different tables is unsound: A at 100/100 masks B at 20/10. Group member comparisons, not timestamps. Progress counts are not acknowledgements. |
| 038 backup | `BackupService.put` receives a whole byte array, hashes it and allocates encrypted bytes before storing the slot. Default cap is 512 MiB. | This is a separate server-key, at-rest path, not the 010 client-encrypted mirror. Clarify custody at upload. Bound concurrent backup memory and drill restore before increasing size limits. A user backup is not PostgreSQL disaster recovery. |
| 039/040 reads | Share links and owner JWTs are distinct authorities; `MeDataController` uses the authenticated principal and reuses `UserChartsService`. `me.html` destroys/recreates chart instances for trend and HR. | Preserve scoped projections; never introduce a response cache keyed by route alone. Profile chart interactions and stale/out-of-order responses before optimizing canvas drawing. |

## Risks ordered by impact

1. **Missing history after a nominally successful pull.** `SyncService.buildPullSql`
   filters `server_updated_at > since` and sorts only by that timestamp.
   `buildUpsertSql` stamps a batch at transaction time with second precision.
   A page ending partway through a second advances past its siblings.
   Descending inclusive paging can repeat the same boundary. E2E orders ties
   by blind key but does not carry that key in the next request. A tie-breaker
   alone also does not solve late commit visibility. Treat this as a protocol
   migration, not an index fix.
2. **Record and sync state are not one unit of work.** Swift's mutable dirty
   stamps and highwaters are in `SyncCursorStore` (preferences), outside the
   SQLite transaction. Android's mutable snapshot policy differs. Whole capped
   snapshots, filtered/undecodable rows, and late-arriving measurements all
   need explicit replay tests. `SyncCoordinator` records decode errors but can
   still advance through the page. Never acknowledge an unapplied row.
3. **Source loss and ambiguity.** `SyncService.dedupeSleepSessions` physically
   deletes outranked overlapping observations across sources after every sleep
   upload. Ranking for display is not a reason to erase provenance. Window
   reconciliation is destructive if the sender does not own a complete window.
   Do not use absence from a capped page as deletion.
4. **High fan-out on an unchanged sync.** 036 reduces client probes, but
   `SyncService.status()` runs MAX and COUNT separately for each of 42
   registered tables: 84 SQL calls per plaintext probe, also used by the web
   summary. Under concurrent writes, counts and maxima can describe different
   snapshots. This is the first bounded optimization candidate. Keep the wire
   representation, table order, zeros for empty tables and tenant filters.
5. **Large-account cost is still proportional to history.** Exact counts in
   status, per-upload quota counts over four streams (`QuotaService`) and
   whole-user sleep deduplication are separate costs. Quota estimates count
   incoming updates as additions, and concurrent checks are not reservations.
   Measure each independently; a faster status endpoint does not fix quota or
   enforce retention.

## Proposed target (not implemented by this assessment)

```mermaid
flowchart LR
  Source --> TX[SQLite transaction: observation + revision + outbox]
  TX --> Projection[Changed stream/day -> derived score -> local UI]
  TX --> Workers[One account coordinator, bounded stream workers]
  Workers --> Inbox[Authenticated idempotent batch]
  Inbox --> Commit[PG transaction: operations + receipt + stream revision]
  Commit --> Workers
  Commit --> Delta[Revision-paged changes incl. tombstones]
  Delta --> Apply[SQLite transaction: applied IDs + observations + checkpoint]
  Apply --> Projection
```

Keep the modular monolith. Version the sync protocol alongside v1; do not
reinterpret existing timestamps as new cursors. Serialize revision assignment
and commit per tenant/stream, or use an equivalent commit-visible log. Keep
the stable operation ID across retries. Key an inbox receipt by account, stream
and operation; return an existing receipt for a replay, reject an ID reused
with a different payload. Apply remote changes without generating new outbound
operations. Migrate existing installs via a bounded baseline snapshot and
checkpoint; define an explicit resnapshot response for expired cursors.

Record provenance, measurement time and source record ID separately from
replication revision. Append immutable observations. For editable records,
require expected revision, surface competing edits, and retain source-scoped
tombstones until offline clients can resnapshot safely. In E2E mode the service
orders opaque changes; clients resolve content. No plaintext metadata about
health values is needed for the receipt.

Model local availability, connection, upload and download as independent axes.
A locally saved record is visible immediately, even offline or while retrying.
Workers expose queued, active, retry deadline, failed or conflict per direction.
An upload is acknowledged only by a durable receipt for that revision; fully
synchronized requires no unacknowledged local changes *and* applied checkpoints
through every known stream head. An absent/stale head is unknown. Invalidate
only affected stream/day plus downstream rolling windows, atomically with the
input change; cache identity includes algorithm version, preferences and all
input revisions. Do not persist a "fully synced" Boolean.

## Capacity and verification plan

At an illustrative 48 probes per daily active account, uniformly spread, 10k,
100k and 1M DAU imply 5.6, 55.6 and 556 probes/s respectively. At 84 SQL
calls/probe the last tier is ~47k calls/s **before** uploads or pulls. This is
demand arithmetic, not measured throughput. Model charging-time bursts,
multiple devices, account history and opt-in rates in a load generator.
Budget all replica pools together (`DB_POOL_MAX` defaults to 50 per replica).
Check pool wait, database CPU, query plans/buffers, bytes and backup I/O before
adding replicas, Redis, partitions or another service. Consider a transactional
summary per stream only if exact counts remain the limiting read cost; it adds
write amplification and must reconcile with deletes and older writers.

`RateLimitFilter` keeps per-user or per-IP Bucket4j buckets in process-local
maps. Replica-local quotas multiply with replica count and old keys can remain
resident. Measure key cardinality and heap over a sustained multi-tenant run;
bound retention before introducing a shared limiter. Keep limits for large
backups distinct from interactive reads. `SyncMetrics` measures the JDBC
portion of upload/pull, not the cost of validation, quota, serialization or
waiting for admission: collect route latency alongside it.

For rendering, `SleepView.dataKey` includes `repo.refreshSeq`; broad refreshes
can invalidate its cached model even with unchanged sleep inputs. On Android
`SleepScreen` already projects the live state into a backfill note and freshness
snapshot; `TodayScreen` uses a derived live snapshot but also reads `live`
directly in parts of its UI. Instrument recompositions by subtree before
introducing another global state holder. Count delivered samples and rendered
HR updates separately: suppressing the latter must never drop the former.
For Recovery/Sleep/Strain, include an edit in the *middle* of the cached
history with unchanged row count and endpoints in the dependency test.

| Order | Milestone and acceptance gate |
|---|---|
| 1 | Measure actual status service percentiles on isolated PostgreSQL. Reduce round trips only if correctness is unchanged for empty, populated and other-tenant tables. No wire change or mobile migration. |
| 2 | Test 2+ same-stamp pages, reverse commit order, interrupted pull, duplicate upload after lost ACK, concurrent edit and delete/restore on real PostgreSQL and both SQLite clients. Introduce revision/receipt protocol behind negotiated capability. Compare final stored rows, not counters. |
| 3 | Correct stream-level state derivation, encrypted channel and failure routing; bind only affected UI. Exercise onboarding, offline edits and reinstall from both backup mechanisms. |
| 4 | Record Instruments/Perfetto traces on named devices: launch, Today to detail, charts for 30/365/1095 days, two-hour workout, BLE plus Health ingest and foreground/background transitions. Report p50/p95/p99, RSS, energy, frames and query counts. Target interaction p95 <100 ms; verify no UI-thread database waits. Use identical seed and build type. |
| 5 | Ramp synthetic accounts, batch size, jitter and worker concurrency; test restore traffic beside normal incremental sync. Report request percentiles, pool occupancy, retry/queue age, rows applied/skipped and durability after restart. Rehearse isolated database restore with measured recovery point/time. |

Use existing request tracing and Micrometer on the backend with bounded
route/stream/outcome labels. Inspect DB work separately from end-to-end HTTP.
Debug-only device counters and local traces are sufficient for frame, CPU,
battery and crash diagnostics; do not introduce app analytics. No payloads,
phrases, headers, share tokens, raw account identifiers or health values in
benchmark output or logs. Production latency, battery life, crash-free sessions
and million-user capacity are not established by this document.

## First measurements and changes

### Hosted status (TESTED)

Local Apple M4, arm64, JDK 21, PostgreSQL 16 in Colima. One tenant, one
synthetic HR observation per hour, one unrelated tenant row, all other tables
empty. Each benchmark invokes the real Spring service with a transaction-bound
connection: ten warm-ups, then 100 individual calls, nearest-rank percentiles.
Fixture generation, assertions, HTTP, authentication and UI are outside the
timer. Each before/after run used a fresh migrated database.

| Fixture | Before p50 / p95 / p99 (ms) | After p50 / p95 / p99 (ms) |
|---|---:|---:|
| Empty | 26.207 / 46.541 / 64.144 | 1.972 / 4.240 / 5.306 |
| 30 days (720) | 32.384 / 45.943 / 53.588 | 1.582 / 2.820 / 3.044 |
| 365 days (8,760) | 32.596 / 50.430 / 57.034 | 2.138 / 3.924 / 5.035 |
| 1,095 days (26,280) | 34.322 / 46.878 / 71.643 | 3.376 / 6.146 / 6.440 |

`fc64544574` replaces 84 JDBC calls with one `UNION ALL` over registry-owned
tables, preserving explicit tenant predicates and registry order. The service
still counts rows: this reduces round trips, not the asymptotic cost of exact
counts. No client or schema changes. The benchmark checks every returned
table, including empty tables and exclusion of the other tenant, on every run.

Reproduce with `TEST_DB_URL` pointing to a **disposable** PostgreSQL 16
database and `TEST_DB_USERNAME` / `TEST_DB_PASSWORD` set for that database:
`mvn -f server/pom.xml -Dtest=SyncStatusBenchmark test`. For the baseline
use the same benchmark class on the parent of `fc64544574`. No health
fixtures or account credentials are needed from a running MOVA installation.

### Step coverage (TESTED)

The physiological-day owner loop calls `WhoopStore.stepTimestampCoverage`
for every candidate device and day. Its combined `MIN(ts), MAX(ts)` visits
the entire matching primary-key range. The Kotlin DAO already seeks in both
directions with `ORDER BY ts LIMIT 1`. `63f51ce842` applies those two seeks in
one statement and one read snapshot on Apple. No additional index, schema
migration, cache or stored-value change.

Swift 6.3.3, debug build on the same M4; real migrated in-memory GRDB store,
86,400 synthetic steps in one day. Ten warm-ups, 100 timed store calls:

| Measurement | Before p50 / p95 / p99 | After p50 / p95 / p99 |
|---|---:|---:|
| One device, one dense day | 3.231 / 4.505 / 6.098 ms | 0.054 / 0.075 / 0.093 ms |

`EXPLAIN QUERY PLAN` reports a covering `(deviceId, ts)` range search in the
old plan and two covering scalar subqueries in the new one. The improvement
comes from stopping after one entry per subquery, not from avoiding a table
scan. The boundary test covers another owner, singleton and empty ranges,
and inclusive-start/exclusive-end behavior. Run
`MOVA_BENCH_STEP_COVERAGE=1 swift test --package-path Packages/WhoopStore --filter StepSampleTests`.
These timings are neither phone wall times nor whole-day scoring latency.

### Verification boundaries

- 36 sync API tests and four status benchmark cases passed on the measured
  server implementation. Full `mvn verify` on the `main` baseline plus the
  optimization: **135 run, 11 failed**, in `MeDataApiTest`, `ShareApiTest`
  and `E2eApiTest`. The checkout's independent repair `ab831bfc47` is not on
  local `main`. Applying only the status change to that existing head
  (`48018650e5`) and running `mvn verify` against a third fresh PostgreSQL
  instance: **135 passed**. No branches merged.
- The full `WhoopStore` suite exited 0 with the dense benchmark enabled.
  The matched before/after `StepSampleTests` runs each passed all ten tests.
- A single-threaded service benchmark is not a concurrent user load test.
  No physical Android or connected Apple device was identified for a wear
  trace. Device interaction p95, battery, live BLE and sustained multi-user
  capacity remain unverified. No hosted CI run, push or deployment.

### Account tier confirmation (TESTED on the mobile coordinators)

`f54ed50fd` changes both `SyncCoordinator` implementations: a confirmed
missing bundle (the protocol's 404) selects the at-rest tier; failure to look
up or parse the bundle stops the row pass with `e2e:tier-unconfirmed`.
Previously, both outcomes selected the at-rest tier. This change does not set
a locked flag, clear keys, advance cursors or mark rows uploaded on uncertainty.
It does not change crypto primitives or govern the separate profile/backup
APIs. The account-settings display also needs an explicit unknown state.
Server-side enforcement for older clients and concurrent mode changes remains
a separate enrollment/protocol requirement.

Mac `StrandTests/SyncCoordinatorPullGateTests`: 7/7 passed. Android
`ProfileSyncSessionTest`: 4/4 passed, then `assembleFullDebug
testFullDebugUnitTest` succeeded (6,433 reported, eight skipped, zero failures
or errors). Both coordinator tests feed a malformed bundle through a local
transport and assert the same diagnostic and exactly one bundle request, no
data request. These are deterministic application integration tests, not a
completed two-phone recovery drill.

`Tools/check.sh --quick --base main`: source hygiene and i18n passed; tools
Python failed two parity-governance inventory/baseline assertions. There is
no all-green CI claim. Do not rewrite governance baselines to hide failures.
