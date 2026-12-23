# Hosted sync protocol

This document specifies the wire contract for MOVA's **opt-in hosted backend** — the
MOVA-operated secondary store that lives in `server/` in this repository. Protocol
version **1.0**. It is the two-way counterpart to the one-way
[`PUSH_PROTOCOL.md`](PUSH_PROTOCOL.md): the on-device SQLite store stays
authoritative (local-first), the server is a secondary copy, and sync is strictly
opt-in. A user who never creates an account keeps the full offline experience
unchanged.

The boundaries that hold (from [`SCOPE.md`](SCOPE.md) §"Hosted backend" and
[`proposals/scope-change-hosted-backend.md`](proposals/scope-change-hosted-backend.md)
§3, accepted 2026-09-10):

- **Opt-in only.** No account is required to use MOVA. The server never becomes a
  prerequisite for the BLE strap path or any local feature.
- **Local-first.** The on-device SQLite store remains the sole authority for offline
  use. Sync runs in an independent background job and must never delay or interfere
  with strap sync (the #1314 precedent).
- **Parity.** The sync client is built on **both** Swift (`Strand/`) and Android
  (`com.mova.*`) with byte-identical stored values and platform-neutral dedup keys
  (FNV-1a over UTF-16), per the cross-platform parity contract in
  [`CLAUDE.md`](../CLAUDE.md). A sync layer on one platform only is a parity violation.
- **Security.** TLS 1.2+ in transit; envelope encryption at rest with KMS-managed
  per-tenant keys; OAuth 2.1/OIDC auth with PKCE, short-lived access tokens,
  refresh-token rotation; per-user data isolation with row-level security; secrets
  via a secret manager (never in-repo). See §"Security".

This protocol is **versioned**. A breaking change bumps the major version and is
negotiated via the `MOVA-Sync-Version` header before any health data is read.

## 1. Transport and authentication

All endpoints are served over **HTTPS only** (TLS 1.2+, HSTS, no plaintext fallback).
Plain HTTP is never accepted. The base path is `/api/v1`.

### 1.1 Account auth (OAuth 2.1 + PKCE)

The mobile client performs the OAuth 2.1 Authorization Code flow with **PKCE**
natively against the user's chosen provider (Google / Apple Sign-In). The client
generates a `code_verifier` and `code_challenge`, completes the provider consent,
and receives the provider's **OIDC ID token**. The ID token is sent to MOVA once:

```http
POST /api/v1/auth/oauth HTTP/1.1
Content-Type: application/json
MOVA-Sync-Version: 1.0

{"provider":"google","idToken":"<provider-id-token>","email":"user@example.com"}
```

The server **verifies** the ID token (issuer, audience, signature against the
provider JWKS, `sub` claim) and issues MOVA's own access + refresh tokens. MOVA
never stores the provider refresh token; only a stable `(provider, providerUserId)`
link is persisted. From then on, the client uses MOVA tokens, not provider tokens.

Password accounts (email + password) are also supported for users who prefer them:

```http
POST /api/v1/auth/register   {"email","password","displayName",
                              "acceptedTermsVersion","acceptedPrivacyVersion","ageAttested"}
POST /api/v1/auth/login       {"email","password"}
```

Registration and OAuth **account creation** must carry the user's consent record
(GDPR Art 9(2)(a) / Art 7): which Terms version and Privacy Policy version were
accepted, plus the minimum-age attestation (`ageAttested`, must be `true`). The
server stores these on `user_account` with a server-side `consented_at`
timestamp. OAuth sign-in to an **existing** account does not re-collect consent.

### 1.2 Token model

| Token | TTL | Storage | Rotation |
|---|---|---|---|
| Access token (JWT, `type:"access"`) | 15 min (configurable) | In-memory / Keychain / Keystore | Short-lived; never persisted server-side |
| Refresh token (JWT, `type:"refresh"`) | 30 days | Keychain / EncryptedSharedPreferences | **Rotated on every refresh**; old token revoked |

```http
POST /api/v1/auth/refresh  {"refreshToken":"<old>"}   →  {accessToken, refreshToken}  (new pair; old refresh revoked)
POST /api/v1/auth/logout   {"refreshToken":"<old>"}   →  204  (revokes the refresh token)
```

Refresh-token rotation: each refresh issues a new pair and **revokes** the old
refresh token (stored by SHA-256 hash). A reused (already-revoked) refresh token
is rejected with `401`; the client re-authenticates. Password change revokes all
of the user's refresh tokens.

All sync requests carry the access token:

```http
Authorization: Bearer <access-token>
MOVA-Sync-Version: 1.0
```

A `401` (expired/invalid access token) triggers a single refresh; a second `401`
forces re-authentication. The client never retries health-data requests with a
known-bad token.

## 2. Identity and storage scope

The authenticated **user id** (UUID) scopes every row. The server adds `user_id` to
every data table and every query is filtered by it — this is the primary
row-isolation boundary, reinforced by PostgreSQL row-level security policies
(§"Security"). A request never sees another user's rows.

`device_id` is the on-device strap identifier (the local `device` table id), scoped
under the user. Two users who happen to use the same strap id never collide because
the composite primary key is `(user_id, device_id, …)`. `sourceId` (a per-install
UUID) is not required for hosted sync — the user account is the identity — but the
client MAY send it as `X-Source-Id` for diagnostics; it is not part of any
primary key.

## 3. Upload (batch upsert)

One request upserts rows for **one table**. The on-device database is authoritative;
the server applies rows as idempotent upserts on the natural key + user_id.

```http
POST /api/v1/sync/upload HTTP/1.1
Content-Type: application/json
Authorization: Bearer <access-token>
MOVA-Sync-Version: 1.0

{"table":"hr_sample","rows":[
  {"device_id":"my-whoop","ts":1723939201,"bpm":61,"synced":1},
  {"device_id":"my-whoop","ts":1723939202,"bpm":62,"synced":1}
]}
```

For the four mutable streams (§7.2) the request MAY carry an optional
`window` object declaring the authoritative replacement range; see
"Absence-means-delete" in §6/§7.2:

```json
{"table":"daily_metric","rows":[ … ],
 "window":{"deviceId":"my-whoop","column":"day","from":"2026-10-01","to":"2026-10-31"}}
```

- One request = one table, at most **5,000 rows** and **4 MiB** decoded JSON.
- `rows` is a JSON array of objects keyed by **column name** (snake_case, matching
  the registry below). SQL `NULL` is JSON `null`; integers/reals are JSON numbers;
  text is a JSON string; booleans are JSON booleans. `BYTEA` columns (`frames_blob`,
  `samples`, `fields`) arrive as base64 strings and are decoded server-side.
- The vestigial `synced` column is sent as-is for schema parity but has no
  server-side meaning.
- **Conflict resolution = last-write-wins by server time.** The server upserts with
  `ON CONFLICT (user_id, <natural key>) DO UPDATE SET <non-key cols> = EXCLUDED.<col>,
  server_updated_at = now()`. There are no vector clocks: the local store is
  authoritative and the server is a secondary copy, so the most recent upload for a
  given natural key wins. A re-upload of identical data is a no-op upsert.
- **Idempotency:** upserts are idempotent on the natural key. Retrying a failed
  upload with the same rows is safe and produces the same stored state.
- **Quota:** the server enforces a per-user row quota (default 100,000); an upload
  that would exceed it returns `413 QUOTA_EXCEEDED` before any row is written.

Response:

```json
{"table":"hr_sample","inserted":2,"updated":0,"deleted":0}
```

`inserted` is the total rows affected by the upsert (insert + update; PostgreSQL
`ON CONFLICT DO UPDATE` returns 1 for both). `updated` is reserved (0 in v1.0; the
batch API cannot distinguish insert from update without `RETURNING`). `deleted`
is the number of rows removed by a `window` reconcile (0 when no window is sent).

Errors: `400` (unknown table / validation failure / oversized batch), `401`
(auth), `413` (quota), `429` (rate limit), `5xx` (retryable).

## 4. Pull (incremental download)

```http
GET /api/v1/sync/pull?table=hr_sample&since=0&limit=1000 HTTP/1.1
Authorization: Bearer <access-token>
MOVA-Sync-Version: 1.0
```

- `since` is the client's last `upTo` highwater (server `server_updated_at`, epoch
  seconds). `0` pulls everything for that table.
- `limit` caps the page (default 1,000, max 5,000). Rows are returned in ascending
  `server_updated_at` order so the client can advance its highwater.
- The response includes `upTo` (the max `server_updated_at` in this page) and
  `hasMore` (whether more rows exist above `upTo`).

```json
{
  "table":"hr_sample",
  "since":0,
  "upTo":1723939202,
  "rows":[{"device_id":"my-whoop","ts":1723939201,"bpm":61,"synced":1,"server_updated_at":1723939202}],
  "hasMore":false
}
```

The client persists `upTo` per table and uses it as `since` for the next pull. A
pull never returns rows from another user. `BYTEA` columns come back as base64
strings.

## 5. Sync status

```http
GET /api/v1/sync/status HTTP/1.1
Authorization: Bearer <access-token>
```

Returns the last `server_updated_at` and row count for every syncable table for the
authenticated user — used by the client to decide whether a pull is needed and to
show sync health.

```json
{"tables":[{"table":"hr_sample","lastUpdatedAt":1723939202,"count":1024}, …]}
```

## 6. Deletion and the right to erasure

- **Row-level deletes within a mutable window** are conveyed by the absence-means-
  delete rule for the four mutable replace-window streams (§7.2): the client sends
  the current authoritative window — `{"deviceId","column","from","to"}` on the
  upload request — and the server deletes rows for that `device_id` in
  `column ∈ [from, to]` absent from the replacement batch. `column` must be the
  table's window column (`day` for `daily_metric`/`journal`, `start_ts` for
  `sleep_session`/`workout`); a window on an append stream is rejected with `400`.
  The delete runs in the same transaction as the upsert. Append streams carry no
  per-row tombstone in v1.0.
- **User-initiated account + data deletion (GDPR Art. 17 / CCPA):**

```http
DELETE /api/v1/account HTTP/1.1
Authorization: Bearer <access-token>
```

Soft-deletes the account (anonymizes PII, sets `status='DELETED'`, revokes all
refresh tokens) and schedules hard deletion of all the user's data rows. A second
confirm step hard-deletes after a grace window. This is the user-initiated
counterpart to the admin soft/hard-delete path.
- **Admin path:** `POST /api/v1/admin/users/{id}/delete` (soft, anonymizes PII) and
  `DELETE /api/v1/admin/users/{id}` (hard, requires soft-delete first), audit-logged.

## 7. Version 1 stream registry

The registry is the finite set of syncable tables. A table present in the on-device
database is **not** implicitly syncable. The server's `TableRegistry` is the
authoritative list; it is a superset of the 12 v1 push streams in
[`PUSH_PROTOCOL.md`](PUSH_PROTOCOL.md). Column names are snake_case and match the
PostgreSQL schema in `server/src/main/resources/db/migration/`.

### 7.1 Append streams (idempotent upsert, no windowing)

| `table` | Natural key | `data` columns |
|---|---|---|
| `hr_sample` | `device_id`, `ts` | `bpm`, `synced` |
| `rr_interval` | `device_id`, `ts`, `rr_ms`, `seq` | `synced`, `ord`, `src_channel`, `ts_suspect` |
| `event` | `device_id`, `ts`, `kind` | `payload_json`, `synced` |
| `battery` | `device_id`, `ts` | `soc`, `mv`, `charging`, `synced` |
| `spo2_sample` | `device_id`, `ts` | `red`, `ir`, `synced` |
| `skin_temp_sample` | `device_id`, `ts` | `raw`, `synced`, `aux1_raw`, `aux2_raw` |
| `resp_sample` | `device_id`, `ts` | `raw`, `synced` |
| `gravity_sample` | `device_id`, `ts` | `x`, `y`, `z`, `synced`, `dyn_accel` |
| `step_sample` | `device_id`, `ts` | `counter`, `activity_class`, `synced` |
| `ppg_hr_sample` | `device_id`, `ts` | `bpm`, `conf`, `synced` |
| `sleep_state_sample` | `device_id`, `ts` | `state`, `raw_byte` |

### 7.2 Mutable streams (authoritative replacement within a window)

These mirror the four mutable push streams. The client sends the current
authoritative state for a window; the server upserts the rows and deletes rows in
the window absent from the replacement (absence-means-delete). In v1.0 the hosted
sync uses the same per-row upsert + windowed-delete semantics as upload/pull: the
client uploads the current rows for the window and the server reconciles.

| `table` | Natural key | `data` columns |
|---|---|---|
| `daily_metric` | `device_id`, `day` | `total_sleep_min`, `efficiency`, `deep_min`, `rem_min`, `light_min`, `disturbances`, `resting_hr`, `avg_hrv`, `recovery`, `strain`, `exercise_count`, `spo2_pct`, `skin_temp_dev_c`, `resp_rate_bpm`, `steps`, `active_kcal_est`, `spo2_red`, `spo2_ir`, `avg_sdnn`, `skin_temp_c`, `sleep_hr_only` |
| `sleep_session` | `device_id`, `start_ts` | `end_ts`, `efficiency`, `resting_hr`, `avg_hrv`, `stages_json`, `user_edited`, `start_ts_adjusted`, `motion_json`, `sleep_state_json`, `staging_sparse` |
| `workout` | `device_id`, `start_ts`, `sport` | `end_ts`, `source`, `duration_s`, `energy_kcal`, `avg_hr`, `max_hr`, `strain`, `distance_m`, `zones_json`, `notes`, `route_polyline`, `steps` |
| `journal` | `device_id`, `day`, `question` | `answered_yes`, `notes`, `numeric_value` |

### 7.3 Bookkeeping / registry / import streams

| `table` | Natural key | Notes |
|---|---|---|
| `device` | `id` | Strap registry |
| `paired_device` | `id` | v15 paired-device registry |
| `cursors` | `name` | Local bookkeeping |
| `apple_daily` | `device_id`, `day` | Apple Health daily |
| `apple_step_hour` | `device_id`, `ts` | Apple Health hourly steps (iOS v38) |
| `coach_message` | `id` | Coach conversation history (iOS v43 / PRD-K2); not in `.movabak` |
| `metric_series` | `device_id`, `day`, `key` | Imported metric series |
| `day_ownership` | `day` | Day→device ownership |
| `lab_marker` | `id` | Lab Book |
| `live_session` | `device_id`, `start_ts` | Live HR sessions |
| `dismissed_workout` / `dismissed_sleep` | `device_id`, `start_ts` | Android tombstones |
| `ppg_waveform_sample` / `raw_imu_sample` / `v18_aux_sample` | `device_id`, `ts` | Raw waveform/IMU/aux (`BYTEA` payload). `ppg_waveform_sample` also carries `burst_index`, `base_code`; `raw_imu_sample` was retired on-device (iOS v41 / Room 34→35) and is kept for older app builds only |
| `oura_raw` | `device_id`, `endpoint`, `document_id` | Oura import (iOS) |
| `score_input_provenance` | `device_id`, `day`, `key` | Score provenance |
| `lift_exercise` | `id` | Lift log exercise vocabulary (iOS v46 / Room 39→40); unique per (`device_id`, `name`) |
| `lift_program` | `id` | Lift log saved programs |
| `lift_program_item` | `id` | Lift log program lines (targets) |
| `lift_session` | `id` | Lift log sessions; unique per (`device_id`, `start_ts`, `sport`) — the paired `workout` row's natural key |
| `lift_set` | `id` | Lift log per-set rows |
| `ecg_waveform_sample` | `device_id`, `ts`, `sequence` | Flash-banked MG ECG record, verbatim inner bytes (iOS v48 / Room 41→42, #2847). `record` is `BYTEA`; `sequence` is in the natural key because two R16 records can share a strap-second |
| `raw_batch` | `batch_id` | Raw outbox (transient, prunable) |

### 7.4 Dedup keys (cross-platform parity)

Cross-platform dedup keys that cross the sync boundary use a **platform-neutral
algorithm**: FNV-1a over UTF-16 code units — never Swift `hashValue` (randomized)
or Kotlin `hashCode`. The two clients must produce byte-identical keys for the
same input so a row uploaded from Android and pulled on iOS (or vice versa) dedups
to the same row. This is the #1 parity rule from [`CLAUDE.md`](../CLAUDE.md).

## 8. Security

- **In transit:** TLS 1.2+ everywhere, HSTS (`max-age=31536000; includeSubDomains`),
  no plaintext fallback, no redirect following for sync.
- **At rest (defense in depth):**
  - PostgreSQL transparent encryption (TDE / volume encryption) for the database.
  - **Application-level envelope encryption** for biometric payloads: each user
    has a KMS-managed data-encryption key (DEK); biometric columns are encrypted
    with the DEK before storage; the DEK is wrapped by a KMS-managed key-encryption
    key (KEK) and stored alongside the user. Per-tenant key separation means one
    user's DEK cannot decrypt another's data.
  - The columns subject to envelope encryption are the biometric payloads: HR/HRV
    /SpO₂/sleep/skin-temp sample values and the mutable metric caches. Non-biometric
    bookkeeping (device registry, cursors) is stored in plaintext under TDE.
- **Authentication:** OAuth 2.1 + PKCE for mobile clients; OIDC ID-token
  verification (issuer/audience/signature against provider JWKS); short-lived
  access tokens; refresh-token rotation with reuse detection.
- **Authorization:** per-user data isolation via `user_id` on every table +
  PostgreSQL row-level security policies as a second layer. Authorization tests
  verify a user can never read or write another user's rows.
- **Key management:** secrets (JWT signing key, DB credentials, KMS credentials)
  via a secret manager / KMS — **never in-repo**. `server/k8s/secrets.yml` is
  gitignored and must never be committed.
- **Data minimization & retention:** the server stores only what the client syncs;
  a per-user row quota prevents unbounded growth; the right-to-erasure path (§6)
  satisfies GDPR Art. 17 / CCPA.
- **Audit & breach response:** tamper-evident audit log (`AuditLogService`) for
  admin actions; access logging; an incident-response plan is required before
  launch (committed in the accepted proposal).

## 9. Versioning and negotiation

`MOVA-Sync-Version: 1.0` is sent on every sync request. The server selects the
first version it supports. No common version fails with `406` before health data is
read. Unknown optional object members are ignored within a supported major version.
Adding a table or an optional column is a minor-version change; a breaking change
to an existing table's key/columns is a major-version change.

## 10. Client behaviour contract (parity)

- Sync runs in an **independent background job** after a successful strap offload.
  Receiver latency, failure, or misconfiguration must never delay or interfere with
  the strap sync path (the #1314 precedent). Offline fully works without an account
  or network.
- The client tracks a per-table pull highwater (`upTo`) and uploads local changes
  since the last successful upload. Retries use the same rows (idempotent upserts).
- A `401` triggers a single refresh; a second `401` forces re-authentication.
- Both Swift and Android clients must produce byte-identical stored values and
  platform-neutral dedup keys (FNV-1a over UTF-16). A sync layer on one platform
  only is a parity violation.
