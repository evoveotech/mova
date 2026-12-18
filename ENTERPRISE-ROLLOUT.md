# MOVA enterprise rollout — runbook

Status as of 2026-12-18 (rev 2). Decisions locked: **noncommercial (PolyForm NC)** ·
**NO org — repo stays on the `evoveotech` user account** · **private until the
legal gate passes, then public** · **pause upstream syncs pending ryanbr's reply
to #2993** (revisit ~2027-01-01).

## Phase 1 — Legal foundation ✅ done

- [x] `LICENSE` → PolyForm NC 1.0.0 verbatim, dual copyright
      (NoopApp / Evoveo Tech), both `Required Notice:` lines
- [x] Restored `NOTICE`, `ATTRIBUTION.md`, `DISCLAIMER.md` (dropped by rebrand)
- [x] Swept all "proprietary software" claims across 9 files (AGENTS, CLAUDE,
      README badge + 3 blocks, BUILD, CONTRIBUTING, DATA_MODEL, FEATURES,
      server/AGENTS) → fork-of-NOOP / PolyForm NC language
- [x] Replaced the "do not reference upstream" rule — attribution is
      license-required, not optional
- [x] Secrets scan clean: no committed keys/tokens; `.gitignore` covers
      keystores, `secrets.*`, `secrets.yml`, real xcconfigs

## Legal gate — must ALL pass before flipping the repo public

| # | Check | Status |
|---|---|---|
| 1 | LICENSE = PolyForm NC + Required Notices carried | ✅ |
| 2 | NOTICE/ATTRIBUTION/DISCLAIMER present + accurate | ✅ |
| 3 | No proprietary relicensing claims anywhere | ✅ |
| 4 | No committed secrets (rerun scan on the merge to main) | ✅ now — re-run at flip |
| 5 | Git history review — no secrets in *history* (not just tree) | ⏳ run `gitleaks`/trufflehog before flip |
| 6 | **Trademark check on "MOVA"** — existing brands exist (MOVA vacuums, MOVA International); nominative risk for an app-store product name. Decide name or accept risk | ⏳ owner decision |
| 7 | Contributor terms — inbound=outbound documented in CONTRIBUTING | ✅ (optional upgrade: DCO sign-off line in PR template) |
| 8 | Upstream relationship described honestly in README | ✅ |

## Phase 2 — Repo shape (user-account model, no org)

- Canonical repo: **`evoveotech/noop`** (private now) → rename to
  **`evoveotech/mova`** when convenient (GitHub auto-redirects the old name).
- `evoveotech/noop-1` — keep forever: the fork-network bridge to ryanbr/noop.
- Collaborator model: free user accounts allow unlimited private-repo
  collaborators — invite shortlist members directly (no org needed).
- **When flipped public**: private→public flip is a repo setting; public repos
  get branch protection + CODEOWNERS enforcement **free** (no Team plan needed).

### Branch protection on `main` (apply when public)
- Require PR, 1 approval + code-owner review
- Required checks: Swift Packages, Android, Tools Python, i18n Coverage,
  Parity Governance, App build, Source Hygiene
- Dismiss stale reviews on new commits; linear history optional

## Phase 3 — Governance ✅ done (files committed)

- [x] `.github/CODEOWNERS` — 9 seats, defaulting to @evoveotech until staffed
- [x] `SECURITY.md` — private advisory flow, 72h ack / 14d fix targets
- [x] `GOVERNANCE.md` — roles, lazy consensus (48h / 7d for BLE+migrations+legal),
      binding vetoes, release authority
- [x] `CODE_OF_CONDUCT.md` — Contributor Covenant 2.1
- [x] CI enabled on evoveotech/noop: Swift Packages, Android, Tools Python,
      i18n, Source Hygiene, Parity Governance, App build
- [ ] GitHub Projects board + label taxonomy at flip:
      `seat:{ble,analytics,android,apple,i18n,tools,server}`,
      `impact:{crash,data-loss,ux,i18n}`, `parity-violation`, `good-first-issue`

## Phase 4 — Community surface

- Now: private repo, invited collaborators only.
- At public flip: enable Discussions, publish `good-first-issue` seeds,
  contribution ladder per GOVERNANCE.md.

## Phase 5 — Team building: candidate shortlist

| Handle | Seat fit | Evidence |
|---|---|---|
| **kavemang** | ANDROID + TOOLS lead | 61 merged upstream PRs (2nd only to ryanbr) |
| **matthiasthomas** | ANALYTICS / CORE | Oracle-tested fixes — half our landed batch |
| **pipiche38** | BLE / Oura lead | ~15 merged Oura PRs; volunteered on #2993 |
| **AlexSchmidt1999** | APPLE | Apple perf/charts (#2804 landed) |
| **UtkuDenizAltiok** | ANALYTICS + copy/UX | 15 merged: sleep math, formatters |
| **liaolo** | APPLE design | iOS redesign (#1068) |
| **rodrigosa7** | APPLE | Alarms, Apple Health |

Outreach can start **now** via upstream threads (private invites = email/
username through repo settings). No need to wait for the public flip.

## Open items

- Trademark decision on "MOVA" (gate item 6)
- Git-history secret scan before flip (gate item 5)
- Apple Developer ($99/yr) + Play Console ($25) — only when releases start
- `ios-testflight` / `fork-release` workflows stay disabled until secrets exist
- `sync-upstream` workflow stays disabled per "wait on ryanbr"
