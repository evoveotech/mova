# 008 — Avatar sync (profile v2)

> **Status:** DRAFT
> **Branch:** `devin/008-avatar-sync` · **Depends on:** unified-profile-sync (merged #2366) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Sync the user's profile avatar across devices for signed-in accounts as a separate
account-scoped image resource — normalized, metadata-stripped, removable on every
device, erased on account deletion — while unsigned-in/local avatars stay exactly as
today: local-only, never uploaded.

## User stories

- As a signed-in user, my chosen avatar follows me to a second device.
- As a user, no image leaves my device until I explicitly enable account sharing —
  a picked photo is local by default.
- As a user, removing the avatar or deleting my account removes it everywhere.

## Product reference

[`docs/proposals/unified-profile-sync.md`](../docs/proposals/unified-profile-sync.md)
§4 follow-up table (avatar row: separate account-scoped image resource, normalize
dimensions, strip metadata, bound decoded size, removal on every device + erasure)
and §6 ("Avatar blob sync — signed upload URL or a BYTEA column, version 2").

## Functional requirements

- FR-01: Opt-in consent gate before the first upload; signed-out/local picks never
  hit the network.
- FR-02: Server resource design: dedicated avatar endpoint (signed upload URL or
  `BYTEA` column — decide in spec review, record the decision), encrypted at rest
  under the existing per-user DEK path.
- FR-03: Client normalization: bounded decode size, dimension cap, metadata strip,
  single canonical format.
- FR-04: Removal propagates: delete on one device deletes everywhere; account
  erasure covers the resource (GDPR cascade like `user_profile`).
- FR-05: Account switching never shows the previous account's image.

## Non-functional requirements

- NFR-01: No upload before consent; no image bytes inside routine profile PUTs.
- NFR-02: Parity: identical fetch/cache/removal semantics on both clients.
- NFR-03: Offline rule intact — unsigned-in path unchanged.

## Scope and out of scope

In scope: upload/fetch/remove resource + client pick/normalize/cache + consent +
erasure wiring. Out of scope: avatar editing/filters, social/profile-page features,
E2E-encrypted avatars (v2 key model is spec 010's problem).

## Existing reusable components

`user_profile` encryption path (V12 DEK) + RLS template (V13) in `server/`; the
unified "You" screen's avatar slot; existing local-avatar storage.

## Affected source files

`server/` (endpoint + migration + RLS + erasure/export hooks), `Strand/`/`StrandiOS`
profile surfaces, `android/…` profile surfaces, sync client on both platforms.

## Dependencies on other features

Unified profile (#2366, merged). Server deploy ordering: accepting server before
enabled clients (the dayCycleMode precedent).

## Cross-platform parity plan

Cache/removal semantics and consent gate identical; image normalization params
fixed constants on both clients.

## Measurable acceptance criteria

- AC-01: No network call for a local pick before opt-in consent (testable).
- AC-02: Upload → second device fetches + renders the same normalized image.
- AC-03: Remove on one device → absent on the other after sync; account erasure
  deletes the resource.
- AC-04: Account switch renders no stale image.
- AC-05: Oversized/corrupt picks rejected client-side with an honest error.

## Automated testing requirements

Server endpoint + RLS + erasure tests (`@WebMvcTest`/service per precedent);
client normalization unit tests; consent-gate tests.

## Manual validation requirements

Two devices on one account: pick → sync → remove → re-pick; account switch;
airplane-mode cache behavior.

## Definition of Done

Resource live behind consent on both clients + server, erasure/export wired,
validation recorded in PROGRESS.md.
