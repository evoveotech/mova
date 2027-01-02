# MOVA 2027.01 — Branch & PR Inventory (final consolidation)

Audit of every open PR and remote branch vs `release/2027.01` and `origin/main`.
Fetched: `git fetch --all --prune`. 27 remote branches, 7 open PRs.

## Open PRs — all 7 already integrated into release/2027.01

| PR | Head → Base | Integrated via | Status |
|---|---|---|---|
| #2409 infra audit | `devin/infra-audit-jan27` → main | `9a4102a19c` | Content on release; PR stays open vs main |
| #2408 account/backend | `devin/account-backend-features` → main | `2a57d71959` | same |
| #2410 Polar PMD gate | `devin/001-polar-pmd-gate` → main | `eda3627bff` | same |
| #2414 stream liveness | `devin/2413-stream-liveness-watchdog` → main | `b804e7762a` | same |
| #2411 UX polish | `devin/ux-polish-batch` → main | `0b7eb42ba2` | same |
| #2412 metric bindings | `devin/metric-explanation-bindings` → `devin/ux-polish-batch` | `20e414a088` | same |
| #2415 specs 041–044 | `devin/forge-unplanned-batch` → main | `8c7d327e7f` | same |

**Retarget attempt:** `gh pr edit 2409 --base release/2027.01` → GitHub rejects:
"no new commits between base and head" — every head is already fully contained in the
release branch, so there is nothing to retarget or re-merge. PRs remain open against
`main` and will resolve when `release/2027.01` merges to `main` (requires owner approval).

## Remote branches merged into release/2027.01

| Branch | Commits | Status |
|---|---|---|
| `devin/sync-tier-check` | 5 vs main | **MERGED `74aabfca6`** — sync perf chain + encryption-tier defer gate |
| `devin/performance-sync-assessment` | 1 | fully contained in sync-tier-check (`8edfcd2b4e`) |
| `devin/sync-status-query` | 2 | contained (doc + `57ccfe64cb`) |
| `devin/step-coverage-seeks` | 3 | contained (`2ef7b9d7ca` in chain) |
| `devin/sync-status-integration` | 2 | contained: `ab831bfc47` already on release via #2408 merge; `48018650e5` patch-identical to `57ccfe64cb` (verified via `git patch-id --stable` = `76b6101191…`) |

## Remote branches whose content is already on main (stale tracking branches)

| Branch | Why nothing to merge |
|---|---|
| `epic/forge-port` | MERGED via PR #2392 (Dec 29) — spec files + code verified on `origin/main` |
| `devin/027-goal-progress-clarity` … `devin/034-muscle-map` (8 branches) | spec stack inside the forge-port epic merge; spec docs + code confirmed on `origin/main` |
| `devin/weather-header-default-on` | MERGED via PR #2382 (Dec 27, squash) — content on main |

## Remote branches explicitly deferred (not merged)

| Branch | Reason for deferral |
|---|---|
| `devin/024-apple-type-ramp` | Named `wip` commit, spec 024 type-ramp sweep — incomplete work-in-progress outside the 2027.01 scope; no PR; merging would import half-finished typography churn. Left for its own spec cycle. |

## Uncommitted work (not touched, per rules)

- `mova/` checkout on `devin/metric-explanation-bindings`: stale pre-PR snapshot of specs
  041–044 (superseded by #2415) + untracked `PERFORMANCE_SYNC_ASSESSMENT.md`. Content is on
  the release via the sync-tier-check merge; the checkout is left as-is per
  "do not discard uncommitted changes in other worktrees".
- 5 local stashes parked by the owner (sync-tier-check WIP, priorAnchored baseline, etc.).

## Local-only branches

- `devin/metric-explanation-bindings` (mova checkout) — pushed PR #2412 head; integrated.
- `release/2027.01` (this worktree) — the release branch itself.
