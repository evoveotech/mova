# MOVA Governance

How decisions get made, who can make them, and how to earn more say. This file
is the authority — if a practice and this document disagree, fix the practice.

## Roles

| Role | What they can do | How you get it |
|---|---|---|
| **Owner** | Org/repo admin, releases, secrets, role changes | Evoveo Tech |
| **Maintainer** | Merge to `main`, cut release candidates, manage milestones | Appointed by Owner after sustained maintainer-quality work |
| **Domain lead** | Binding review in their seat (see `CODEOWNERS`): CORE, BLE, ANALYTICS, ANDROID, APPLE, I18N, TOOLS, SERVER, DOCS | Appointed by Owner + Maintainers from senior contributors |
| **Triager** | Label, reproduce, and route issues; cannot merge | ~10 useful issue reports or reviews |
| **Contributor** | Anyone whose PR lands | First merged PR |

## Decision rules

1. **Lazy consensus** — a PR with the required approvals and green checks may
   merge after **48 hours** of quiet (7 days for anything touching BLE write
   paths, migrations, or `LICENSE`/legal files).
2. **Binding vetoes** (must be resolved before merge, not after):
   - BLE seat on anything in the radio/write path.
   - Owner on license, scope, or privacy-boundary changes.
   - Any maintainer on a parity-contract violation (see below).
3. **The parity contract is non-negotiable** — analytics, stored data,
   migrations and dedup keys must be byte-identical across Swift and Kotlin
   twins, verified by oracle tests, not by eye (`AGENTS.md` §parity). A PR that
   lands one platform only needs a documented reason in the PR body.
4. **Disagreements** escalate: PR discussion → domain lead → maintainers →
   Owner, whose call is final. No silent closes — every rejected contribution
   gets a reasoned reply.

## Merge requirements (target state)

- 1 approval minimum; 2 when a PR touches two or more CODEOWNERS seats.
- Green CI on every job that covers the change (know the gaps —
  `AGENTS.md` §"What each CI job covers" lists them; app-target Swift is only
  validated when `app-build` runs).
- BLE-path PRs additionally need a statement of what was tested on real
  hardware, and which strap family.

## Releases

- Owner (or a maintainer delegated in writing) signs releases. Release notes
  are generated from `CHANGELOG.md`; version bumps follow semver-ish
  `MAJOR.FEATURE.PATCH` until 1.0.
- No release ships with an open crash-class or data-loss-class bug on the
  milestone.

## Scope & license

MOVA is **noncommercial** (PolyForm NC 1.0.0 — see `LICENSE`). The hosted
backend is opt-in only and can never become a prerequisite for the BLE path.
Changes to scope, license, or the privacy boundary are Owner-only decisions
documented as an ADR in `docs/proposals/`.

## Amending this file

Changes require Owner approval and land by PR like any other change.
