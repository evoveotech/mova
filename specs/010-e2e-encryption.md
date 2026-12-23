# 010 — End-to-end encryption for hosted sync

> **Status:** DRAFT
> **Branch:** `devin/010-e2e-encryption` · **Depends on:** hosted backend shipped; unified-profile-sync (merged #2366) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Upgrade hosted sync from envelope-encrypted-at-rest (server-held DEKs, the committed
v1 tier) to **end-to-end encryption with client-held keys** as an opt-in tier: the
server stores ciphertext it cannot read, keys derive from user-held material, and
device migration works through a recovery path the user controls.

## User stories

- As a security-conscious user, I can opt into a mode where MOVA's server never sees
  my health data in plaintext.
- As a user, I understand the trade: losing my recovery material means my synced
  data is unrecoverable — the app says so plainly before I opt in.

## Product reference

[`docs/proposals/unified-profile-sync.md`](../docs/proposals/unified-profile-sync.md)
§6: "Full E2E encryption (client-held keys) — out of scope for v1;
envelope-encrypted at rest is the committed tier." [`docs/SCOPE.md`](../docs/SCOPE.md)
hosted-backend controls.

## Functional requirements

- FR-01: Key design decided before code: client-side DEK/KEK derivation, recovery
  material UX (recovery phrase / keychain escrow / second-device approval — pick
  one primary path, record the decision and rejected alternatives).
- FR-02: Opt-in per account, never default; the at-rest-encrypted tier remains
  available and unchanged for users who don't opt in.
- FR-03: Server accepts and serves ciphertext transparently; no per-field server
  reads — the merge granularity that requires plaintext moves client-side.
- FR-04: New-device bootstrap for an E2E account goes through the recovery path;
  lost recovery material → honest unrecoverable state, no backdoor.
- FR-05: Migration story for existing non-E2E accounts (re-encrypt under client
  keys) or explicit "new accounts only" — decide and record.

## Non-functional requirements

- NFR-01: Keys never leave the device unwrapped; server never holds usable
  plaintext key material.
- NFR-02: Parity: identical crypto construction + wire format on both clients;
  oracle-tested byte-identically.
- NFR-03: Auditability: the construction is documented in-repo and follows
  published, reviewed primitives — no custom crypto.

## Scope and out of scope

In scope: opt-in E2E tier for synced profile + health payloads. Out of scope:
E2E-encrypted avatars-by-default (inherits this tier's key model if it lands),
server-side search/sorting over ciphertext (impossible — explicitly excluded),
changing the offline path in any way.

## Existing reusable components

V12 envelope-encryption DEK path + V13 RLS template in `server/`; sync protocol v1
document shapes; platform keychain/keystore.

## Affected source files

`server/` (ciphertext-transparent endpoints, account crypto-mode flag), sync
clients both platforms, key-management UX, docs.

## Dependencies on other features

Hosted backend must be live; specs 007–009 shape the synced payload surface this
encrypts. External: privacy/legal review per the accepted hosted-backend proposal.

## Cross-platform parity plan

Crypto construction is the highest-stakes parity surface in the project: identical
KDF params, identical wire format, oracle-test vectors cross-verified.

## Measurable acceptance criteria

- AC-01: Server-side inspection shows only ciphertext for opted-in accounts.
- AC-02: Second-device bootstrap via recovery path works; wrong material → honest
  failure.
- AC-03: Opt-in is reversible-informative (the consequence copy is shown before
  enablement) and the non-E2E tier is untouched.
- AC-04: Cross-platform round-trip: Swift-encrypted payload decrypts in Kotlin and
  vice-versa (test vectors).

## Automated testing requirements

Crypto unit tests + cross-platform vectors; server ciphertext-transparency tests;
recovery-path tests.

## Manual validation requirements

Two devices on one E2E account; lost-recovery simulation; upgrade path from a
non-E2E account if FR-05 chooses migration.

## Definition of Done

Opt-in E2E tier live with documented construction, or descoped with the decision
recorded. Parity green; legal/privacy review noted; PROGRESS.md updated.
