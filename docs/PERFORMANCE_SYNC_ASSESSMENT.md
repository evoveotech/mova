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
