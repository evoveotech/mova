# Security Policy

## Scope

MOVA is an offline-first companion for WHOOP straps and (gated, in-tree) Oura
rings. It handles **biometric data** (heart rate, HRV, SpO₂, sleep, skin
temperature) and speaks directly to radio firmware over BLE. Treat anything
that could expose user health data, brick a strap, or weaken the clean-room
posture as security-sensitive.

## Reporting a vulnerability

This is a private repository. If you are a collaborator, report privately:

- Open a **GitHub private vulnerability report** (Security tab → Advisories →
  "Report a vulnerability"), or
- Message a maintainer directly — never file a public issue describing an
  exploitable flaw.

Include: affected version/commit, platform (macOS / iOS / Android / watchOS),
reproduction steps, and impact. We aim to acknowledge within **72 hours** and
to ship a fix or mitigation within **14 days** for exploitable issues.

## Hard rules (enforced in review)

- **BLE**: no destructive commands — firmware/DFU, ship-mode, power-cycle,
  force-trim, fuel-gauge reset, or anything that can brick, wipe, or
  permanently alter a device. New write commands are issue-first and must be
  shown reversible (see `docs/CONTRIBUTING.md` §BLE safety contract).
- **No secrets in-repo**: keystores, signing keys, API keys and
  `server/k8s/secrets.yml` must never be committed. If you suspect a secret
  was committed, report it immediately as a vulnerability.
- **No proprietary vendor material**: WHOOP firmware, decompiled app code,
  logos/assets, or DRM circumvention — see `DISCLAIMER.md`.
- **Telemetry**: no user-behaviour analytics that leave the device. The opt-in
  hosted backend may carry operational telemetry tied to the opt-in account
  only (see `docs/proposals/scope-change-hosted-backend.md`).

## Supported versions

MOVA has no stable release line yet; `main` is the supported branch. When the
release train starts, the current + previous minor release will receive
security fixes.
