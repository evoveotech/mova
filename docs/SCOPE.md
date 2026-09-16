# Scope & non-goals

NOOP exists to give you **your own strap data, offline and on-device** — and, if you opt in, to sync
it to a NOOP-operated hosted backend that acts as a secondary store. That mission sets hard limits on
what belongs in the app. This page names the WHOOP-app features that stay **out of scope** — and the
local equivalents that stay **in scope** — so a parity proposal has a standing answer before a PR is
opened. It does not change the constraints stated in [AGENTS.md](../AGENTS.md), the
[Contributing guide](CONTRIBUTING.md), or the [Disclaimer](../DISCLAIMER.md); it maps them onto specific
features so the boundary is discoverable.

## The constraints this follows from

NOOP is **offline-first, on-device, and anonymous by default**: the local on-device SQLite store is
the sole authority for offline use, no account is required, and **not a medical device** (see the
[Disclaimer](../DISCLAIMER.md#5-not-a-medical-device)). Those are hard constraints, not preferences.
The **opt-in hosted backend** (scope change accepted — see
[`proposals/scope-change-hosted-backend.md`](proposals/scope-change-hosted-backend.md)) is the one
deliberate exception: a NOOP-operated secondary store that users may opt into. It never replaces
local-first, never becomes a prerequisite for the BLE strap path, and never carries user-behaviour
telemetry. The default-off Experimental self-hosted push (#1314) remains available as the
user-owned-endpoint export path. Everything else on this page is a consequence of these constraints,
not a separate rule.

## Out of scope

These map to features visible in WHOOP-app reverse-engineering, but they conflict with the constraints
above. They are out of scope **unless the project deliberately changes its scope** in a tracked issue.

| Feature (WHOOP parity) | Why it's out of scope | Ref |
|---|---|---|
| Possible-arrhythmia / diagnostic-style alerts | A medical-device-style claim. NOOP is explicitly **not a medical device** and must not tell a user they may have a health condition. | #752 |
| User-behaviour analytics / crash-reporting that phones home | App-side behavioural tracking is out of scope. (Operational server telemetry tied to the opt-in account is in scope — see "Hosted backend" below.) | — |
| Making the hosted backend non-optional | Requiring an account, depending on endpoint availability for core behaviour, or breaking offline-first. The opt-in boundaries below are the floor. | — |
| Anything requiring medical claims | Fails the "not a medical device" hard constraint directly, regardless of where data is stored. | — |

## In scope — the local, non-diagnostic equivalents

The point of a boundary is to say what *is* welcome. These stay in scope because they run entirely
on-device from NOOP's own data and make no medical claim.

- **Local rhythm instrumentation.** Surfacing RR/IBI or beat-to-beat variability for the user's own
  curiosity is fine **only** as **default-off instrumentation** with explicit **non-diagnostic** wording
  — never an alert, never a health warning, never "possible arrhythmia" language, and never feeding a
  downstream gate. This mirrors the physiological-signal rule in
  [AGENTS.md](../AGENTS.md): an unproven derivation lands as instrumentation, not a shipped feature.
- **Local notifications from NOOP's own metrics** — charge, alarm, sync state — computed on-device.
- **Local export / import / reporting** — your data leaves only when *you* export it, including the
  explicit, default-off standing export described below.
- **Offline insights and explainers** that need no cloud identity.

## Hosted backend (in scope — opt-in secondary store)

The scope change in [`proposals/scope-change-hosted-backend.md`](proposals/scope-change-hosted-backend.md)
was **accepted**. NOOP may run a NOOP-operated hosted backend (server code in `server/` in this
repository) that stores synced user data server-side. It is in scope **only** while all of these
boundaries hold — they are the floor, not a ceiling:

- **Opt-in only.** No account is required to use NOOP. Users who do not opt in keep the full offline,
  on-device experience unchanged — no network egress, no change to battery, screens, scores, or local
  behaviour.
- **Local-first.** The on-device SQLite store remains the sole authority for offline use. The server
  is a **secondary store**, not a replacement. Sync runs in an independent background job after a
  successful strap offload; receiver latency, failure, or misconfiguration must never delay or
  interfere with the strap sync path (the #1314 precedent). Offline still fully works without an
  account or network.
- **Accounts are opt-in** and exist only to attribute a user's synced data. There is no anonymous
  user-behaviour telemetry; the server may carry **operational** telemetry (service health, error
  rates) tied to the opt-in account, never biometric payload contents.
- **Parity.** The sync client must be built on **both** Swift (`Strand/`) and Android (`com.noop.*`)
  with byte-identical stored values and platform-neutral dedup keys (FNV-1a over UTF-16), per the
  cross-platform parity contract in [CLAUDE.md](../CLAUDE.md). A sync layer on one platform only is a
  parity violation.
- **Security architecture (non-negotiable).** Because stored data includes biometrics
  (HR/HRV/SpO₂/sleep/skin temp), the backend must, before launch: TLS 1.2+ in transit; envelope
  encryption at rest with KMS-managed per-tenant keys; OAuth 2.1/OIDC auth with PKCE, short-lived
  tokens, refresh-token rotation; per-user data isolation with row-level security; secrets via a
  secret manager (never in-repo — `server/k8s/secrets.yml` must never be committed); data-minimization
  and a user-initiated right-to-erasure path; access/audit logging with a breach-response plan; and a
  documented threat model.
- **Compliance.** A privacy/legal review for target jurisdictions (GDPR Art. 9 / HIPAA / comparable
  regimes) is committed to before launch. The DISCLAIMER §5 "not a medical device" notice protects
  the *app*; it does not exempt a *data controller* of health data from health-data law.
- **Wire format.** The sync wire format, auth, conflict-resolution, and deletion semantics are
  versioned in a new `docs/SYNC_PROTOCOL.md`, versioned like [`PUSH_PROTOCOL.md`](PUSH_PROTOCOL.md).

## Experimental exception — self-hosted one-way push

Issue #1314 deliberately changed the scope for one narrow export path. NOOP may offer a
**default-off Experimental** client that sends incremental data to an HTTP(S) endpoint the user owns
and configures. It remains in scope only while all of these boundaries hold:

- With no endpoint configured, it never runs: no network egress and no change to current battery,
  screens, scores, or local behaviour.
- It runs in an independent background job after a successful strap offload. Receiver latency,
  failure, or misconfiguration must never delay or interfere with the strap sync path.
- It only exports rows. NOOP does not fetch rows, commands, settings, URLs, schemas, or conflict
  decisions from the receiver; the local on-device database remains the sole authority. The receiver
  may advertise only a subset of the client's fixed versioned stream registry so unsupported data is
  not read or sent.
- Identity is local to the installation and device. There is no NOOP account, hosted service,
  third-party destination, or telemetry channel. Endpoint and bearer credential are user supplied.
- This repository ships the client and the versioned [push format](PUSH_PROTOCOL.md), not a server.
  A receiver, dashboard, vault, or agent belongs to the user and lives outside this repository.

This is automated export, not restore or two-way sync. The #1314 path remains a **user-owned,
one-way** export — it does not read data back and ships no receiver in this repository. The
**NOOP-operated** counterpart (accounts, server read-back, two-way sync) is now in scope under the
"Hosted backend" section above, subject to its opt-in and security boundaries. The #1314 feature stays
Experimental until its Android background behaviour is proven quiet and reliable in real-world use.

## Proposing a scope change

Scope changes are deliberate, not incidental. If you believe one of the out-of-scope areas should move,
open an issue that names the constraint it touches and how it would be satisfied — don't open the PR
first. A "WHOOP has it" argument, on its own, is not a reason: NOOP is a clean-room, offline, anonymous
tool, not a WHOOP clone.

> **Accepted scope change:** the hosted-backend proposal in
> [`proposals/scope-change-hosted-backend.md`](proposals/scope-change-hosted-backend.md) was decided
> and accepted (opt-in secondary store, server in this repo, opt-in sync model, compliance review
> committed before launch). The "Hosted backend (in scope)" section above is the result.
