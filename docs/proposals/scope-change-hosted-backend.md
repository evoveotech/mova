# Scope change proposal — hosted backend for MOVA

> **Status: ACCEPTED.** The copyright holder / project owner decided this proposal on 2026-09-10. The
> four decisions in §7 are recorded there. [`CLAUDE.md`](../../CLAUDE.md) and
> [`docs/SCOPE.md`](../SCOPE.md) have been updated to reflect the accepted scope: an **opt-in hosted
> backend** that lives in `server/` in this repository, acting as a **secondary store** (local SQLite
> stays authoritative), with a privacy/legal review committed to before launch. Backend code may now
> be built. This file is retained as the decision record.

## 1. What is being proposed

Add a **MOVA-operated hosted backend** that stores user data server-side, plus the accounts,
authentication, and client sync required to use it, so that users are no longer limited to
on-device-only storage. The stated goal is an "enterprise-level backend … to provide services to
all the users for saving data in our server," with all features storing data securely.

This is a **fundamental reversal** of MOVA's current defining mission. Today MOVA is, per
[`CLAUDE.md`](../../CLAUDE.md):

> offline-by-default, on-device … There is **no MOVA-operated server, no account, no cloud
> dependency, no telemetry**.

and per [`docs/SCOPE.md`](../SCOPE.md):

> MOVA is **offline-first, on-device, and anonymous**: no MOVA-operated server, no account, no
> cloud dependency, no telemetry.

This proposal moves MOVA from "the offline, anonymous alternative" to "a cloud-connected service
with accounts." That is the single most consequential change that can be made to this project. It
should be treated as such.

## 2. Hard constraints this proposal must relax (and cannot relax silently)

Each of these is a *hard constraint* today, not a preference. Accepting this proposal means
deliberately amending or removing every one of them.

| # | Current constraint (citation) | What this proposal requires instead |
|---|---|---|
| C1 | "no MOVA-operated server" — CLAUDE.md, SCOPE.md §constraints | A MOVA-operated server is the core of the proposal. |
| C2 | "no account" / "anonymous" — CLAUDE.md, SCOPE.md §constraints, #755 | User accounts + identity are required to attribute stored data. |
| C3 | "no cloud dependency" / app behaviour must not depend on endpoint availability — SCOPE.md §self-hosted one-way push | If the backend is the store of truth, app behaviour *does* depend on it. |
| C4 | "no telemetry" — CLAUDE.md, SCOPE.md | A multi-tenant service needs operational telemetry to run safely. |
| C5 | The #1314 exception is one-way, default-off, user-owned endpoint, **no receiver shipped in this repo**, no read-back — SCOPE.md §self-hosted one-way push | This proposal ships the receiver in-repo and reads back. It supersedes #1314's boundary. |
| C6 | **PolyForm Noncommercial license** — LICENSE, DISCLAIMER §4 | Hosting a service "for all users" is commercial use, which the current license **does not grant**. A scope change to a hosted service **requires a license change** (or a separate commercial license / dual-license), or the backend cannot lawfully be operated. |
| C7 | "not a medical device" — DISCLAIMER §5 | Storing biometric data (HR, HRV, SpO₂, sleep, skin temp) server-side for multiple users creates health-data regulatory exposure (e.g. HIPAA in the US, GDPR Art. 9 special-category data in the EU/UK, and comparable regimes). This does not make MOVA a medical device, but it makes the *operator* a data controller/processor of health data. |
| C8 | Cross-platform parity contract — CLAUDE.md | A sync layer must be built on **both** Swift and Android with byte-identical stored data, or parity breaks. |

**C6 and C7 are the two that are most often missed and are the hardest to satisfy.** A scope
change to the *docs* does not change the *license*; and moving health data off-device moves the
operator into regulated territory regardless of the app's non-medical disclaimer.

## 3. How each constraint would be satisfied (the required section)

Per SCOPE.md, the proposal must say how each touched constraint would be satisfied. This section
is the substance of the decision.

### 3.1 License (C6) — must change first
- The current PolyForm Noncommercial license forbids commercial hosting. Operating an enterprise
  backend "for all users" is commercial. **Before any code lands**, decide and land one of:
  (a) relicense MOVA to a license that permits commercial hosting (e.g. Apache-2.0 / MIT, or a
  dual-license with a commercial tier); (b) keep the app non-commercial but license the server
  separately under a commercial license in a **different repository**; or (c) an explicit
  commercial-license addendum. Option (b) keeps the existing privacy promise for the app and is
  the least disruptive.
- This is a legal decision, not an engineering one. It needs the copyright holder's explicit
  sign-off ("Copyright 2026 MovaApp" in LICENSE).

### 3.2 Repository boundary (C5) — keep the server out of this repo
- Strong recommendation: **the hosted backend lives in a separate repository**, not in
  `mova/server/`. MOVA-the-app stays the offline, anonymous client and gains an *opt-in* sync
  client. This preserves the existing mission for users who want it, and contains the
  scope-change blast radius.
- The untracked `server/` directory currently in the working tree (including `k8s/secrets.yml`)
  should not be committed as-is. See §6.

### 3.3 Security architecture for stored biometric data (C7) — non-negotiable
"all features store data securely" is the stated requirement. Concretely the backend must
specify, before build:
- **Encryption in transit:** TLS 1.2+ everywhere, HSTS, no plaintext fallback.
- **Encryption at rest:** envelope encryption (KMS-managed keys) for the database and object
  storage; per-tenant key separation.
- **Authentication:** OAuth 2.1 / OIDC, short-lived access tokens, refresh-token rotation, PKCE
  for the mobile clients. No password storage without a vetted argon2id/bcrypt scheme.
- **Authorization:** per-user data isolation; row-level security or strict tenant scoping; no
  shared-tenant leakage. Authorization tests are mandatory.
- **Key management:** secrets via a secret manager / KMS, **never** in-repo. (The current
  `k8s/secrets.yml` in the working tree is exactly what must not ship.)
- **Data minimization & retention:** what is stored, for how long, and a user-initiated
  deletion path (right-to-erasure) that satisfies GDPR/CCPA.
- **Breach response & audit logging:** access logs, tamper-evident audit trail, an incident
  response plan. Health-data breaches are reportable events in most jurisdictions.
- **Threat model:** documented, covering account takeover, token theft, insecure direct object
  references, BLE/sync replay, and a compromised-insider scenario.
- **Compliance review:** because stored data includes HR/HRV/SpO₂/sleep/skin-temp, the operator
  should get a real privacy/legal review for the target jurisdictions before launch. The
  DISCLAIMER §5 "not a medical device" notice protects the *app*; it does not exempt a
  *data controller* from health-data law.

### 3.4 Client sync design (C2, C3, C8) — opt-in, parity, non-destructive
- Sync must be **opt-in**. Users who do not create an account keep the full offline,
  on-device experience unchanged. The local SQLite store remains authoritative for offline use;
  the server is a secondary store, not a replacement for local.
- The sync client must be built on **both** Swift (Strand/) and Android (com.mova.*) with
  byte-identical stored values and platform-neutral dedup keys (FNV-1a over UTF-16), per the
  existing parity contract. A sync layer on one platform only is a parity violation.
- Sync must never block the BLE strap path (per the #1314 precedent: receiver latency/failure
  must not delay strap sync). Local-first remains.
- Conflict resolution policy must be specified (last-write-wins by server time? per-stream
  vector clocks?) and tested on both platforms.

### 3.5 Telemetry (C4)
- Operational telemetry (service health, error rates) is in scope for the *server* repo. It must
  not include biometric payload contents. The *app* must not gain user-behaviour telemetry; only
  sync-layer operational telemetry tied to the opt-in account.

## 4. What documents must change if accepted

- `CLAUDE.md` — remove/rewrite the "no server / no account / no cloud dependency" hard
  constraints; add the opt-in sync model and the parity requirements for sync.
- `docs/SCOPE.md` — move "hosted backend / accounts / cloud sync" from Out-of-scope to In-scope
  with the boundaries in §3; update the #1314 section to reference the new model.
- `DISCLAIMER.md` §4 — reflect any license change; add a data-controller / privacy notice for
  the hosted service.
- `LICENSE` — per §3.1, if relicense is chosen.
- A new `docs/SYNC_PROTOCOL.md` — the wire format, auth, conflict, and deletion semantics,
  versioned like `docs/PUSH_PROTOCOL.md`.

## 5. Risks of accepting

- **Mission reversal.** MOVA's differentiator vs. the WHOOP app *is* offline + anonymous. A
  hosted backend erases that differentiator and makes MOVA a smaller, later entrant in a
  crowded cloud-fitness space.
- **Trust.** Users who chose MOVA *because* it is offline/anonymous may leave when accounts are
  introduced. Mitigation: keep offline fully functional and make sync strictly opt-in.
- **Legal/compliance.** Health-data regulation (HIPAA/GDPR Art.9/etc.) attaches to the
  *operator*, not the app. This is real, ongoing cost, not a one-time doc edit.
- **Security.** A multi-tenant health-data store is a high-value target. One breach can end the
  project. The §3.3 controls are the floor, not the ceiling.
- **License.** If the license is not changed, the backend cannot lawfully be operated at all.
- **Maintenance.** A server is a 24/7 operational burden (uptime, backups, patching, on-call)
  that a hobbyist solo project does not currently carry.

## 6. The untracked `server/` directory in the working tree

Today the working tree contains an untracked `server/` with `auth-service/` (Maven build
output), an empty `Mova/extracted`, and **`k8s/secrets.yml`** (2 KB). None of it is in git.

- `k8s/secrets.yml` must **not** be committed. If it contains real credentials, **rotate them
  now** and move the file to a secret manager / gitignore. (I have not opened it.)
- Untracked build output (`target/`, `extracted/`) should not be committed either.
- Recommendation: do not commit `server/` at all until this proposal is decided. If the
  proposal is accepted with §3.2 (separate repo), this directory's contents move there, not here.

## 7. Decision needed before any code

1. **License:** relicense, dual-license, or separate-repo commercial license? (C6)
2. **Repo boundary:** server in this repo, or a separate repo? (C5 — recommendation: separate)
3. **Sync model:** opt-in secondary store (recommendation) or server-as-source-of-truth? (C3)
4. **Compliance:** is a privacy/legal review for target jurisdictions committed to before launch? (C7)

Until 1–2 are answered, no backend code should be written, because the answer determines *which
repository* the code even lives in and *whether it may be operated*.

### 7.1 Decisions (recorded 2026-09-10)

| # | Decision | Chosen |
|---|---|---|
| 1 | License | The copyright holder ("Copyright 2026 MovaApp") owns this repo and authorizes commercial hosting of the server. A **Commercial License Addendum** is added to `LICENSE` covering the `server/` components. **Open item:** full relicensing of the *app* (which carries third-party contributions) requires those contributors' consent or a CLA; the addendum grants the server-side rights the backend needs now, and the app's license is unchanged pending that consent process. |
| 2 | Repo boundary | **In this repository** (`server/`). The app and server ship together. |
| 3 | Sync model | **Opt-in secondary store.** Local SQLite stays authoritative; the server is a secondary copy. Offline fully works without an account. |
| 4 | Compliance | **Yes — a privacy/legal review for target jurisdictions is committed to before launch.** |

With 1–4 decided, backend code may now be built, starting with the server in `server/` and the opt-in
sync client on **both** Swift and Android in parity.

---

**Process note:** This proposal was the artifact `docs/SCOPE.md` required before a scope-changing PR.
It has been **decided and accepted** (§7.1). `CLAUDE.md` and `docs/SCOPE.md` are updated. The next step
is to build the server in `server/` and the opt-in sync client under the opt-in model, on both
platforms in parity, then open the tracked GitHub issue referencing this file as the decision record.
