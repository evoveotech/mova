# 040 — User-facing web read-only dashboard

| | |
|---|---|
| **Status** | IMPLEMENTING |
| **Branch** | `devin/040-web-dashboard` |
| **Depends on** | Hosted sync (shipped), spec 010 E2E (flag interplay), spec 039 (`shared.html` precedent) |
| **Touches** | `server/` (`me/` package, `UserChartsService` extraction, `me.html`, SecurityConfig), tests |

## Problem

Account users' data already lives server-side in queryable mirrored tables,
and the **admin** dashboard already renders it (`dashboard.html` →
`/api/v1/admin/users/{id}/charts/*`). But the user themselves has no way to
see their own synced data in a browser — the only read surface is the app.
"Let me look at my recovery trend on my laptop" requires admin access today.

This spec adds a **user-facing, read-only web dashboard**: the user signs in
with their MOVA account on a served page and gets the same chart set the
admin explorer shows — daily metrics trend, recovery heatmap, sleep sessions,
workouts, and a 24h HR chart.

## Design decisions

- **Reuse the admin chart SQL, not the shared-link projection.** The admin
  chart endpoints already implement the merge rules (multi-device day merge,
  sleep dedup, all-NULL-day guards). Duplicating them would fork those rules;
  the queries are extracted into `UserChartsService` taking a `userId`, and
  both the admin controller (auth + audit) and the new user controller
  (auth = user JWT, id = `SecurityUtils.currentUserId()`) call it.
- **User JWT, not a new credential.** `POST /api/v1/auth/login` already
  issues `accessToken`/`refreshToken`; the page stores them in
  `sessionStorage` (cleared on tab close — a read-only dashboard does not
  need a persistent web session). On 401 the page returns to the sign-in
  form; it does not attempt refresh — refresh tokens exist for the app's
  long-lived sessions, and a web viewer asking again is honest.
- **One static page, no build step.** `me.html` under
  `src/main/resources/static/`, plain HTML+JS with Chart.js 4.4.1 from the
  same CDN `dashboard.html` already uses — consistent provenance, no new
  dependency.
- **Read-only by construction.** The `/api/v1/me/charts/*` surface exposes
  only GET chart endpoints — no POST/PUT/DELETE exist on the namespace.
- **E2E accounts get an honest label.** For an account with an `e2e_bundle`
  row, the newest rows are ciphertext the server cannot read. `GET
  /api/v1/me/summary` returns `e2e: true` and the page shows "data synced
  after end-to-end encryption was turned on isn't visible here" rather than
  silently showing a truncated trend — the same labeling rule spec 010 set
  for `shared.html`.

## Requirements

- FR-01: `GET /api/v1/me/summary` — authenticated user's `{email,
  displayName, e2e, tables:[{table,count,lastUpdatedAt}]}` (per-table counts
  reuse `/sync/status` semantics) for the header strip.
- FR-02: `GET /api/v1/me/charts/daily-metrics?days=` — day-merged metrics,
  identical merge rules to the admin twin.
- FR-03: `GET /api/v1/me/charts/recovery-heatmap?days=` — daily recovery for
  the heatmap grid.
- FR-04: `GET /api/v1/me/charts/sleep-sessions?limit=` — deduped sessions
  with stages_json.
- FR-05: `GET /api/v1/me/charts/workouts?limit=` — recent workouts with
  zones_json.
- FR-06: `GET /api/v1/me/charts/hr?date=` + `GET
  /api/v1/me/charts/hr-dates` — 24h HR in 5-min buckets + day picker data.
- FR-07: `GET /api/v1/me/charts/workouts/{startTs}/hr?endTs=` — per-workout
  HR curve in 1-min buckets.
- FR-08: `me.html` — email+password sign-in → summary strip + score rings +
  daily-metric trend (7/30/90/365 selector), recovery heatmap, sleep
  sessions, workouts list (click → HR curve), 24h HR chart with day picker.
- FR-09: `e2e: true` accounts see the labeling note; the dashboard is not
  offered as a decryption surface (no phrase input — non-goal).
- FR-10: No user-content mutation, no admin data, no other users' data —
  every query is scoped to the caller's `currentUserId()`.

## Non-requirements / non-goals

- Editing or deleting data from the web (read-only by construction).
- Coach-seat or shared-dashboard views (spec 039's `shared.html` is the
  sharing path).
- Web-based sync control, account management, or password reset UX beyond
  the existing `reset-password.html`.
- E2E ciphertext decryption in the browser — the DEK never leaves devices;
  a web crypto layer is a documented future option, not this spec.
- Localization of the web page (matches `dashboard.html`/`shared.html` —
  English only).

## NFRs

- NFR-01: `/api/v1/me/**` requires a user JWT; unauthenticated → 401.
- NFR-02: No audit-log rows for self-reads (audit is for admin actions on
  other users' data; self-reads are ordinary traffic).
- NFR-03: Same payload caps as the admin twin (`days ≤ 365`, `limit ≤ 365`,
  heatmap ≤ 730, bucket downsampling unchanged).
- NFR-04: Tokens in `sessionStorage` only — never written to `localStorage`,
  cookies, or URLs.

## Acceptance criteria

- AC-01: 401 on every `/api/v1/me/**` endpoint without a valid user JWT.
- AC-02: A user's chart response contains only their rows — user A's request
  never surfaces user B's data (the path carries no user id at all).
- AC-03: `me.html` signs in with a real account and renders each section;
  sign-out returns to the form and drops the token.
- AC-04: For an `e2e_bundle`-holding account, `summary` returns `e2e: true`
  and the page renders the labeling note.
- AC-05: Admin endpoints unchanged — `UserDataController` keeps its auth,
  audit, and identical responses after the extraction.
- AC-06: Integration test covers AC-01/AC-02/AC-04 + a happy-path
  daily-metrics read.
