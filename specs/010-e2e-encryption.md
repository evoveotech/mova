# 010 — End-to-end encryption for hosted sync

> **Status:** IN REVIEW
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

## Decisions (recorded before implementation)

### FR-01 — Key design: recovery phrase (chosen over keychain escrow and device approval)

- **Chosen:** 16-word recovery phrase (128-bit entropy, one word per byte over a
  fixed 256-word list) → PBKDF2-HMAC-SHA256 (210,000 iterations, 16-byte random
  salt) → 256-bit key-encryption key (KEK). The KEK wraps a random 256-bit data
  key (DEK) with AES-256-GCM. The server stores only `{ salt, wrapped_dek,
  iterations, key_version }` in `e2e_bundle` — it never sees the DEK or phrase.
- **Rejected — platform keychain escrow:** iCloud Keychain / Android backup move
  key custody to Apple/Google and cannot restore iOS↔Android; weakens the
  "server never sees plaintext" brand claim the feature exists to make.
- **Rejected — second-device approval (as primary):** requires a surviving
  signed-in device; fails the lost-phone/reinstall cases that are the account's
  core promise. Reasonable future convenience layer on top of the phrase.
- Wrong phrase → GCM unwrap fails → honest "that phrase doesn't match" error;
  no backdoor, per FR-04.

### FR-05 — Migration policy: opt-in anytime, no server-side purge

Any account may enable E2E at any time. Enabling writes the key bundle and flips
future syncs to the ciphertext channel; **rows already mirrored in plaintext
stay plaintext** (the server cannot retro-encrypt them — only the client holds
the key). The enable flow states this plainly. Disabling deletes the bundle and
all `e2e_row` ciphertext (unreadable without the DEK anyway) and returns the
account to the at-rest tier; local history is untouched.

### Interaction with 039 (read-sharing) — recorded

The share viewer (spec 039) projects metrics from server-readable rows. For an
E2E account the newest ciphertext rows are unreadable server-side, so shared
pages show only the pre-E2E plaintext history. The public view page labels
this state rather than silently truncating: the share API returns
`e2e: true` on the owner account and `shared.html` shows a "newest data is
end-to-end encrypted" notice. The same applies to any future server-computed
dashboard (spec table): E2E accounts are ciphertext-only there by design.

## Crypto construction (NFR-02/NFR-03 — identical on both clients)

All primitives are platform-standard (CryptoKit / javax.crypto) — no custom
crypto, no external dependencies.

- **Phrase ⇄ entropy:** 16 bytes entropy; byte *i* → `WORDLIST[byte]` (256-word
  fixed list, one word per byte value). Decoding reverses the map. No checksum —
  GCM unwrap authenticates the phrase (wrong phrase fails with an auth error).
- **KEK:** PBKDF2-HMAC-SHA256, 210,000 iterations, 16-byte salt → 32 bytes.
- **Wrapped DEK:** `nonce(12) || AES-256-GCM(KEK, DEK) || tag(16)` = 60 bytes.
- **Row payload:** canonical JSON of the row map (keys sorted; `null`/bool/int/
  string standard literals; non-integral doubles `%.17g`; `Data`/`ByteArray`
  values base64 strings matching the existing BYTEA wire convention) encrypted
  `AES-256-GCM(DEK, plaintext, AAD = table_name)` → `nonce(12)||ct||tag(16)`,
  base64 on the wire.
- **Blind index:** `HMAC-SHA256(DEK, "mova-e2e/v1|" + table + "|" +
  canonicalNaturalKey)` truncated to 16 bytes, where `canonicalNaturalKey` is
  `col=value` joined by `|` over the table's conflict columns in registry
  order. Deterministic so server-side `ON CONFLICT` dedup works exactly like
  the plaintext path, but a server-side dictionary attack on natural keys
  (e.g. guessing `day` values) fails without the DEK.
- **Table/natural-key map:** `SyncTableKeys.swift` / `SyncTableKeys.kt` twin the
  server `TableRegistry` conflict columns — pinned by the crypto oracle vectors.

## Functional requirements

- FR-01: Key design decided before code — recorded above.
- FR-02: Opt-in per account, never default; the at-rest-encrypted tier remains
  available and unchanged for users who don't opt in. Bundle presence on the
  server *is* the flag (`GET /api/v1/e2e/bundle` → 404 = at-rest tier).
- FR-03: Server accepts and serves ciphertext transparently. E2E rows live in a
  dedicated `e2e_row` table (`user_id, table_name, blind_key, ciphertext,
  server_updated_at`) with the same pull-cursor semantics and the same V13 RLS
  policy as plaintext mirrors. Merge granularity is preserved client-side:
  blind keys dedup upserts exactly as natural-key conflicts did; the deleted-
  rows gap is unchanged from v1 (clients never send windows today).
- FR-04: New-device bootstrap for an E2E account goes through the recovery path:
  sign in → bundle exists → "Enter recovery phrase" → derive KEK → unwrap DEK →
  sync resumes. The DEK is cached in platform keychain on devices where the
  phrase was entered/generated, so unlock is once per device. Lost phrase →
  honest unrecoverable state (sync surfaces "restore not possible" rather than
  silently stalling).
- FR-05: Migration — recorded above (anytime opt-in, no purge).
- FR-06: While the account is E2E and the device has no DEK (locked), upload
  AND pull for data tables pause — no plaintext may flow either direction.
  The coordinator skips data sync and the store surfaces `e2eLocked` so the
  account screen can prompt for the phrase.
- FR-07: Disabling E2E requires the DEK to be unlocked or the phrase re-entered
  (prevents a server-compromise attacker who stole a session token from
  flipping the account back to plaintext sync) — implemented client-side;
  `DELETE /api/v1/e2e/bundle` is still token-authorized but the client only
  offers the action from an unlocked state.

## Non-functional requirements

- NFR-01: Keys never leave the device unwrapped; server never holds usable
  plaintext key material (bundle = salt + wrapped DEK + KDF params only).
- NFR-02: Parity: identical crypto construction + wire format on both clients;
  oracle-tested byte-identically (`Tools/E2eCryptoOracle` vectors pinned in the
  Kotlin unit test; the same vectors asserted on the Swift side).
- NFR-03: Auditability: the construction is documented in-repo (this spec) and
  follows published, reviewed primitives — no custom crypto.
- NFR-04: Ciphertext-only downgrade resistance: a locked E2E account produces
  zero plaintext sync traffic (FR-06), so a server-side observer sees the mode
  switch as a traffic cliff, not mixed plaintext/ciphertext rows.

## Scope and out of scope

In scope: opt-in E2E tier for all synced table payloads. Out of scope:
E2E-encrypted avatars-by-default (inherits this tier's key model if it lands),
server-side search/sorting over ciphertext (impossible — explicitly excluded),
changing the offline path in any way, re-encrypting pre-E2E plaintext history
(FR-05 decision), second-device approval, key rotation UX beyond
disable→re-enable.

## Existing reusable components

V12 envelope-encryption DEK path + V13 RLS template in `server/`; sync protocol v1
document shapes; platform keychain/keystore; `e2e_row` mirrors the
`server_updated_at` pull-cursor semantics of the plaintext mirrors.

## Affected source files

`server/` (`V24__e2e.sql`, `sync/e2e/*` service+controller+DTOs, security config),
`Strand/Sync/` + `android/…/sync/` (`SyncCrypto`, `SyncTableKeys`, http client
methods, coordinator e2e branch, store/controller state+ops), account screens
both platforms, oracle tool + tests, i18n.

## Dependencies on other features

Hosted backend must be live; specs 007–009 shape the synced payload surface this
encrypts. External: privacy/legal review per the accepted hosted-backend proposal.

## Cross-platform parity plan

Crypto construction is the highest-stakes parity surface in the project: identical
KDF params, identical wire format, oracle-test vectors cross-verified.
`Tools/E2eCryptoOracle` (Swift CLI) emits vectors for phrase⇄entropy, KEK
derivation, wrap/unwrap, blind keys, and row encrypt→decrypt over a spread of
value types; the Kotlin unit test asserts the identical vectors, and the Swift
unit test re-asserts them so neither side can drift.

## Measurable acceptance criteria

- AC-01: Server-side inspection shows only ciphertext for opted-in accounts —
  `e2e_row` carries `blind_key` + `ciphertext` BYTEA only; `BackupApiTest`-style
  integration test asserts a plaintext marker string never appears.
- AC-02: Second-device bootstrap via recovery path works; wrong material → honest
  failure (GCM unwrap error surfaced, no silent plaintext fallback).
- AC-03: Opt-in is reversible-informative (the consequence copy is shown before
  enablement) and the non-E2E tier is untouched.
- AC-04: Cross-platform round-trip: Swift-encrypted payload decrypts in Kotlin and
  vice-versa (test vectors).
- AC-05: Locked E2E account uploads/pulls zero plaintext rows (FR-06): the
  coordinator short-circuits with an `e2eLocked` surface rather than falling
  back to the plaintext channel.

## Automated testing requirements

Crypto unit tests + cross-platform vectors; server ciphertext-transparency tests
(`E2eApiTest` — bundle PUT/GET/DELETE, upload/pull round-trip, RLS isolation);
recovery-path tests; parity-ledger coverage of the new twin functions.

## Manual validation requirements

Two devices on one E2E account; lost-recovery simulation; enable-after-history
behavior (old plaintext rows still visible to the owner via the plaintext pull —
recorded FR-05 consequence); disable→re-enable key rotation.

## Definition of Done

Opt-in E2E tier live with documented construction, or descoped with the decision
recorded. Parity green; legal/privacy review noted; PROGRESS.md updated.
