# MOVA Privacy Policy

**Version 1.0 — DRAFT for counsel review. Do not publish or reference from the app
until approved.**

Fill before publication (owner supplies, counsel confirms):
- `[PUB-1]` Registered entity address of Evoveo Tech (§Controller)
- `[PUB-2]` Production hosting provider name + region (§7)
- `[PUB-3]` Effective date (set at go-live)

- **Controller:** Evoveo Tech — `[PUB-1]` registered address · **privacy@mova.app**
- **Data protection contact:** privacy@mova.app handles all requests (access,
  erasure, portability, complaints). A formal DPO will be appointed if/when
  processing reaches the Art 37 threshold; an Art 27 EU/UK representative will
  be appointed before offering the service to EEA/UK residents if Evoveo Tech
  is not established there.
- **Effective date:** `[PUB-3]`

## 1. What MOVA is

MOVA is a local-first fitness companion app. It works **fully offline with no
account**: data is read from your own wearable over Bluetooth and stored in an
on-device database only. Optionally, you may create a **MOVA account** and sign in
to sync your data to MOVA's hosted backend so it follows you across devices.

## 2. Data we process

| Mode | Data | Where it goes |
|---|---|---|
| Offline (default) | All metrics (HR, HRV, sleep, SpO₂, strain, recovery, workouts, lift log, mood check-ins, imported history) | On-device only. Nothing is transmitted. |
| MOVA account (opt-in) | Email address, display name, credential hash; the synced metric tables above | MOVA-operated backend (PostgreSQL), per-user isolation |
| AI Coach (optional) | A compact metrics summary + your question, only when you ask | The AI provider *you* configure with your own API key |
| Self-hosted push (Experimental, off) | Incremental database rows | An HTTPS endpoint **you** own and configure |
| Update check (on, opt-out) | A public version number read | No identifier, account, or health data sent |

## 3. Legal bases (GDPR)

- **Account registration & sync (Art 6(1)(b))** — performing the service you asked for.
- **Biometric/health data synced to the backend (Art 9(2)(a))** — **explicit consent**,
  collected at account creation (terms + privacy version and age attestation are
  recorded server-side; OAuth sign-ups record the same consent).
- **Legitimate interest (Art 6(1)(f))** — operational telemetry only: service health,
  error rates, security audit logs. Never biometric payload contents; never
  user-behaviour analytics.

## 4. Security measures

TLS 1.2+ in transit; envelope encryption at rest (per-user data-encryption keys,
KMS-managed key-encryption keys); per-user row-level security in the database;
OAuth 2.1/OIDC sign-in with PKCE, short-lived access tokens and rotating refresh
tokens; audit logging; secrets via a secret manager. See `docs/SYNC_PROTOCOL.md`
and `server/docs/adr/ADR-015`, `ADR-016`.

## 5. Your rights

- **Access / portability:** account data export (`GET …/export`, JSON) and the
  `.movabak` full-database backup in-app.
- **Rectification:** data is edited on-device and converges through sync.
- **Erasure (Art 17):** delete your account in-app or via `DELETE` on your account —
  PII is anonymized and sync data removed per the deletion pipeline.
- **Withdraw consent:** deleting your account or signing out ends future
  processing; the offline app remains fully usable.
- **Complaint:** you may complain to your supervisory authority.

## 6. Retention

- **Account + synced data:** kept while the account is active.
- **Deleted accounts:** PII is anonymized immediately on deletion; synced rows are
  purged within **30 days**.
- **Backups:** encrypted, retained **30 days** — residual data of a deleted
  account expires within that window and is never restored for service use.
- **Audit & security logs:** **12 months**, then deleted or anonymized.
- **Consent records:** kept for the life of the account plus the audit-log
  window above, as evidence of consent.

## 7. Subprocessors & transfers

| Processor | Purpose | Data |
|---|---|---|
| `[PUB-2]` Production hosting provider (EU region) | Runs the MOVA backend + database | Encrypted account + synced data |
| GitHub / GHCR (Microsoft) | Source hosting, CI build artifacts, container registry | No end-user personal data |

No sale or sharing of personal data for advertising — ever. If processing moves
outside the EEA, transfers are covered by an adequacy decision or Standard
Contractual Clauses; the processor list above is updated before any change.

## 8. Children

MOVA is not directed at children. You must affirm you are **16 or older** to create
an account — the stricter GDPR default, applied globally for simplicity. If we
learn a younger user registered, the account is deleted.

## 9. Changes

Versioned (`privacyVersion` on your account record). Material changes are shown
in-app and require re-acceptance before continued sync.

## 10. No medical use

MOVA is not a medical device and provides no medical advice (see `DISCLAIMER.md`).
