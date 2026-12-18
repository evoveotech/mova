# MOVA enterprise rollout — runbook

Status as of 2026-12-19 (rev 4). Decisions locked: **noncommercial (PolyForm NC)** ·
**NO org — repo stays on the `evoveotech` user account** · **repo stays PRIVATE**
· **upstream sync dropped entirely** — MOVA is maintained independently; new
features and fixes land here directly (no upstream remote, no sync workflow;
upstream triage docs and the sync workflow deleted).

## Phase 1 — Legal foundation ✅ done

- [x] `LICENSE` → PolyForm NC 1.0.0 verbatim, single copyright
      (Evoveo Tech), `Required Notice:` line
- [x] Restored `NOTICE`, `ATTRIBUTION.md`, `DISCLAIMER.md` (dropped by rebrand)
- [x] Swept all "proprietary software" claims across 9 files (AGENTS, CLAUDE,
      README badge + 3 blocks, BUILD, CONTRIBUTING, DATA_MODEL, FEATURES,
      server/AGENTS) → PolyForm NC language
- [x] `NOTICE` carries the bundled third-party dependency list;
      `ATTRIBUTION.md` records protocol-research provenance
- [x] Secrets scan clean: no committed keys/tokens; `.gitignore` covers
      keystores, `secrets.*`, `secrets.yml`, real xcconfigs

## Legal gate — must ALL pass before enterprise / hosted-service go-live

| # | Check | Status |
|---|---|---|
| 1 | LICENSE = PolyForm NC + Required Notice carried | ✅ |
| 2 | NOTICE/ATTRIBUTION/DISCLAIMER present + accurate | ✅ |
| 3 | No proprietary relicensing claims anywhere | ✅ |
| 4 | No committed secrets (rerun scan on the merge to main) | ✅ now — re-run before launch |
| 5 | Git history review — no secrets in *history* (not just tree) | ⏳ run `gitleaks`/trufflehog before launch |
| 6 | **Trademark check on "MOVA"** — existing brands exist (MOVA vacuums, MOVA International); nominative risk for an app-store product name. Decide name or accept risk | ⏳ owner decision |
| 7 | Contributor terms — inbound=outbound + DCO sign-off required in CONTRIBUTING | ✅ |
| 8 | Ownership consolidated under Evoveo Tech | ✅ (owner assertion; see Open items for residual third-party code) |

## Phase 2 — Repo shape (user-account model, no org)

- Canonical repo: **`evoveotech/noop`** (private now) → rename to
  **`evoveotech/mova`** when convenient (GitHub auto-redirects the old name).
- `evoveotech/noop-1` — no longer needed: it only existed as the fork-network
  bridge to the original upstream repo, and upstream sync is dropped. Safe to
  delete on GitHub (destructive — owner action, not automated).
- Collaborator model: free user accounts allow unlimited private-repo
  collaborators — invite shortlist members directly (no org needed).
- **Repo stays private**: branch protection + CODEOWNERS enforcement on private
  repos needs the paid plan on a user account — evaluate before launch.

### Branch protection on `main` (apply at launch — needs paid plan on a private repo)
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
- [ ] GitHub Projects board + label taxonomy:
      `seat:{ble,analytics,android,apple,i18n,tools,server}`,
      `impact:{crash,data-loss,ux,i18n}`, `parity-violation`, `good-first-issue`

## Phase 4 — Community surface

- Repo stays private: invited collaborators only.
- Contributions come through invited collaborators; inbound=outbound licensing +
  DCO sign-off per CONTRIBUTING still applies.

## Phase 5 — Team building: candidate shortlist

| Handle | Seat fit | Evidence |
|---|---|---|
| **kavemang** | ANDROID + TOOLS lead | 61 merged upstream PRs (2nd by merged-PR count) |
| **matthiasthomas** | ANALYTICS / CORE | Oracle-tested fixes — half our landed batch |
| **pipiche38** | BLE / Oura lead | ~15 merged Oura PRs; volunteered on #2993 |
| **AlexSchmidt1999** | APPLE | Apple perf/charts (#2804 landed) |
| **UtkuDenizAltiok** | ANALYTICS + copy/UX | 15 merged: sleep math, formatters |
| **liaolo** | APPLE design | iOS redesign (#1068) |
| **rodrigosa7** | APPLE | Alarms, Apple Health |

Outreach can start **now** via private invites (email/username through repo
settings).

## Open items

- Trademark decision on "MOVA" (gate item 6) — owner handling
- Git-history secret scan before launch (gate item 5)
- **Commercial-use question for enterprise + hosted service** — the repo stays
  private and the license is PolyForm NC; commercial licensing for enterprise
  customers needs a separate agreement track (counsel). Residual third-party code (vendored protocol packages,
  community RE ports — see ATTRIBUTION.md) needs written grants or replacement
  before any exclusive-rights claim beyond the PolyForm NC distribution.
- Contributor CLA/copyright-assignment decision (DCO sign-off now required;
  a CLA assigns rights — needed if Evoveo ever relicenses commercially)
- Production infra gaps (`server/docs/PRODUCTION_READINESS.md` open items: real
  KMS, TLS termination, secret manager, DEK rotation, non-superuser `mova_app`
  DB role, load/pen test) — owner handling
- Privacy policy (`docs/PRIVACY_POLICY.md`) — drafted with all policy decisions
  made; 3 pre-publication facts to supply (`[PUB-1]` registered address,
  `[PUB-2]` hosting provider, `[PUB-3]` effective date), then counsel sign-off
- Server consent layer — registration now records terms/privacy version + age
  attestation; client sign-up UI must send them before any account can register
- Apple Developer ($99/yr) + Play Console ($25) — only when releases start
- `ios-testflight` / `fork-release` workflows stay disabled until secrets exist
