# 039 — Coach / partner read-sharing

| | |
|---|---|
| **Status** | DRAFT |
| **Branch** | `devin/039-read-sharing` |
| **Depends on** | Hosted sync (shipped), 035 account surface |
| **Touches** | `server/` (migration V23, `share/` package, `shared.html`, SecurityConfig, RateLimitFilter), `Strand/Sync/`, `Strand/Screens/HostedSyncView.swift`, `StrandiOS/`, `android/…/sync/`, `android/…/ui/SyncAccountScreen.kt`, i18n both sides |

## Problem

A signed-in user's data already lives on the server in queryable mirrored
tables (the admin dashboard charts prove it), but there is no way for a user
to *show* that data to anyone else. The classic asks — "let my coach see my
recovery", "let my partner see I slept badly" — require screenshots today.

This spec adds **opt-in, revocable, read-only share links**: the user creates
a link in their account screen, sends it to a coach or partner, and the link
opens a read-only web view of their last 30 days. No viewer account needed;
revoke any time.

Honesty constraint: this is **user-initiated sharing of their own data**, not
behavioural telemetry — the link leaks nothing the user didn't choose to
share, and the payload is a fixed, documented set.

## Design decisions

- **Link tokens, not coach seats.** A coach seat (viewer needs a MOVA
  account) is a bigger product surface — invite flow, viewer onboarding,
  seat management. A capability URL demos in one step and revokes in one
  tap. Seats are a documented non-goal.
- **Token in the URL fragment.** The share URL is
  `<host>/shared.html#t=<token>` — the fragment never reaches the server, so
  the token stays out of access logs, proxy logs, and `Referer` headers. The
  static page reads the fragment and calls the API itself.
- **Token stored hashed.** The server persists `sha256(token)` only — a DB
  leak doesn't leak live links. The plaintext token is returned exactly once,
  at creation.
- **Fixed read-only payload.** v1 shares one set: 30 days of daily metrics
  (same day-merge as the admin `/charts/daily-metrics`), last 10 sleep
  sessions, last 10 workouts. No per-metric scoping — the user either shares
  the set or doesn't create a link.
- **RLS via tenant context.** The public read path resolves the token to an
  owner, sets `TenantContext.set(ownerId)` around its queries, and the V13
  row-level-security policies then naturally scope every read to the owner —
  the same `app.current_user_id` GUC mechanism sync uses.
- **Revoke is immediate and honest.** `revoked_at`/`expires_at` are checked
  on every read; a dead link returns 410 Gone with a page that says so.

## Requirements

### Server

- **FR-01** Migration `V23__share_link.sql`: table `share_link` (
  `id uuid PK`, `user_id uuid NOT NULL REFERENCES user_account(id)`,
  `token_hash bytea NOT NULL UNIQUE`, `label text`,
  `created_at timestamptz NOT NULL DEFAULT now()`,
  `expires_at timestamptz`, `revoked_at timestamptz`,
  `last_accessed_at timestamptz`). Index on `(user_id)` and partial index on
  `token_hash WHERE revoked_at IS NULL`.
- **FR-02** `POST /api/v1/shares` (user JWT): body `{label?, expiresInDays?}`.
  Generates a 128-bit `SecureRandom` URL-safe token, stores only
  `sha256(token)`, returns `{id, token, url}` where `url` is the
  `<host>/shared.html#t=<token>` form. `expiresInDays` clamped to [1, 365],
  null = no expiry. Label trimmed to ≤ 80 chars.
- **FR-03** `GET /api/v1/shares` (user JWT): the caller's links —
  `{id, label, createdAt, expiresAt, revokedAt, lastAccessedAt}` — newest
  first. **Never** includes the token.
- **FR-04** `DELETE /api/v1/shares/{id}` (user JWT): sets `revoked_at` on the
  caller's own link. Idempotent — revoking twice or a stranger's id both 404
  (no existence oracle across accounts).
- **FR-05** `GET /api/v1/shared/{token}` (public, no auth): resolves
  `sha256(token)` → link. Unknown hash → 404; revoked or expired → 410.
  Otherwise sets `TenantContext` to the owner (try/finally clear), records
  `last_accessed_at`, and returns
  `{label, createdAt, metrics, sleepSessions, workouts}` where `metrics` is
  the 30-day day-merged `daily_metric` projection identical to
  `UserDataController.dailyMetrics`, `sleepSessions` the last 10 sessions,
  `workouts` the last 10 — all read under the owner's tenant scope.
- **FR-06** `shared.html` static page: reads `#t=` from `location.hash`,
  fetches FR-05, renders owner label + generated time + a compact read-only
  view (latest-day scores, 30-day recovery/strain/sleep table, sleep and
  workout lists). No Chart.js dependency for v1 — a plain table + text keeps
  the shared surface auditable. Distinct empty/revoked/expired/error states.
  The page carries the line "Shared by a MOVA user — view only. The owner can
  revoke this link at any time."
- **FR-07** `SecurityConfig`: `permitAll` for `/shared.html` and
  `/api/v1/shared/**`. `RateLimitFilter`: `/api/v1/shared/**` gets its own
  tighter bucket keyed by client IP (the endpoint deliberately has no auth).
- **FR-08** `GET /api/v1/shared/{token}/meta` (public): `{label, createdAt,
  active}` for the page header without fetching the data payload. Same
  404/410 semantics.

### Clients (Swift + Kotlin twins)

- **FR-09** `SyncHttpClient`: `createShare(label, expiresInDays)`,
  `listShares()`, `revokeShare(id)` — JSON transport over the existing
  authenticated send path. `ShareLink`/`ShareLinkInfo` DTO twins.
- **FR-10** `HostedSyncStore` / `HostedSyncController`: `shares` published
  state + `refreshShares()`, `createShare(label, expiresInDays)`,
  `revokeShare(id)` — mirror the server-backup ops' shape (busy flag, error
  → user-facing string via `friendly`).
- **FR-11** Account screens gain a **Sharing** section on both platforms:
  create-link button + optional label field, list of live links (label,
  created, expiry, last-viewed), a copy/share action producing the
  `shared.html#t=` URL (base host from the sync session's server URL), and a
  per-row Revoke with confirm.
- **FR-12** Honest UX caption on the section: "Anyone with a link can view
  your last 30 days of recovery, strain, sleep and workouts — no sign-in
  needed. Revoke it any time." (localized all locales, both catalog systems).
- **FR-13** Signed-out users never see the section (sharing is an account
  feature); section hidden when `session == nil` exactly like the existing
  signed-in-only affordances.

### i18n

- **FR-14** All new literals extracted: `values*/share_link.xml` × 11 Android
  locales + `Localizable.xcstrings` entries (en + 11) — no hardcoded English
  in either UI.

## Non-goals

- Account-bound **coach seats** (viewer auth) — link capability only.
- Per-metric scoping, custom date ranges, or "share only sleep".
- Write-back: coach comments, reactions, annotations.
- Rich charting on `shared.html` (Chart.js trends are feature 6's problem).
- Access notifications ("your coach viewed your link") — `last_accessed_at`
  is shown in the owner's list, no push.
- Sharing raw streams (HR samples, RR intervals, waveforms) — daily
  aggregates + session/workout summaries only.

## Acceptance criteria

- **AC-1** `V23` applies cleanly; `share_link` exists with the columns/indexes
  in FR-01.
- **AC-2** `POST /api/v1/shares` returns a token exactly once; a second `GET`
  of the same link never exposes it; `GET /api/v1/shares` lists metadata
  only.
- **AC-3** A valid token's `GET /api/v1/shared/{token}` returns metrics for
  the **owner's** rows only — seeded rows for a second user are absent (RLS
  through `TenantContext`, pinned by test).
- **AC-4** Revoked → 410 on both read endpoints; deleting the link row is not
  required (revocation, not destruction).
- **AC-5** `shared.html#t=<token>` renders the shared view with no auth and no
  token in any request path/header/log — the API call carries the token in
  the URL path only.
- **AC-6** The `shared` API path is in its own rate-limit bucket, separate
  from sync and backup.
- **AC-7** Both account screens show the Sharing section signed-in-only, can
  create → copy URL → revoke end-to-end against a mock client in tests.
- **AC-8** i18n gate: every new literal translated in the full locale set on
  both platforms; `Tools/check.sh` green on all runnable legs.
- **AC-9** `ShareApiTest` (MockMvc) covers create/list/revoke/404/410/owner-
  scoping. Same caveat as 038: runs against Postgres in CI / `docker start
  mova-pg`; local verification is compile + unit level.
