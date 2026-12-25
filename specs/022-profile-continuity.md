# 022 — Profile continuity: civil DOB, serialized merge, session binding

> **Status:** IMPLEMENTING
> **Branch:** `devin/022-profile-continuity` · **Depends on:** unified-profile-sync (#2366, merged) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Close the continuity holes found while investigating "profile reset on update /
reinstall" reports ([docs/proposals/profile-continuity.md](../docs/proposals/profile-continuity.md)):

1. **DOB is stored as an instant, not a calendar date.** Both platforms persist
   local-midnight-at-pick-time and re-format in the *current* zone — verified:
   `1992-02-29` renders `1992-02-28` after moving west, so a travelling user's
   birthday silently shifts on the wire and in pickers.
2. **Concurrent profile PUTs can drop a field.** `ProfileService.put` reads,
   merges, upserts the whole document under ordinary read-committed isolation;
   two devices editing different fields race and the second upsert discards the
   first's change.
3. **Android's profile lane can apply to the wrong account.** Swift's
   `HostedProfileSync.syncNow` re-checks `userId` after each await; Kotlin's
   `ProfileSync.syncOnce` applies/PUTs unconditionally — a mid-cycle account
   switch can merge and push under a session that already changed.
4. **`.movabak` cannot restore an exact birthday.** The whitelist carries an Int
   `profile.age` only, so a manual backup restore re-anchors DOB to "today minus
   N years" and discards the real month/day.

## User stories

- As a user who travels across timezones, my stored birthday never shifts.
- As a user with two devices, edits made near-simultaneously on both devices
  never lose a field.
- As a user switching accounts on one device, a sign-in/out mid-sync can never
  write account A's merge into account B.
- As a user restoring a `.movabak`, my exact birthday (not just age) returns.

## Product reference

[`docs/proposals/profile-continuity.md`](../docs/proposals/profile-continuity.md)
(§"Where continuity can still fail" items 1–4 and the P0/P1 delivery rows);
[`docs/proposals/unified-profile-sync.md`](../docs/proposals/unified-profile-sync.md)
§3.2/§3.3 (wire + merge contract this spec does NOT change).

## Functional requirements

- FR-01: Date of birth persists as a **civil `YYYY-MM-DD` value**, not an
  instant. Swift: `UserDefaults` key `profile.dateOfBirth` becomes a String ISO
  value (the legacy Date object under the same key migrates on first read).
  Android: new SharedPreferences key `date_of_birth_iso` (String); the legacy
  `date_of_birth` millis key migrates on first read, then is removed so a
  downgrade falls back to the mirrored Int `age` instead of crashing on a
  String-under-Long read.
- FR-02: Age derivation, HRmax/zones, onboarding/settings pickers, the
  `/api/v1/profile` wire shape, and the merge contract are **unchanged** — only
  the stored representation changes. The pickers keep a `Date`/`LocalDate`
  surface; the stored string is the source of truth for `syncDocument()`.
- FR-03: `.movabak` adds canonical key `profile.dateOfBirth` (JSON string,
  `YYYY-MM-DD`) on both platforms' whitelists, in the same change. Export emits
  it whenever an ISO DOB is stored; apply prefers the exact DOB over
  `profile.age`; an age-only legacy file re-anchors DOB exactly as today.
- FR-04: `ProfileService.put` serializes merges per account: lock the
  `user_account` row (`SELECT … FOR UPDATE`) before read-merge-upsert so
  concurrent PUTs for one user never lose a field; different users do not block
  each other. Endpoint contract, stored-wins tie rule, encryption and RLS are
  unchanged.
- FR-05: `ProfileSync.syncOnce` (Kotlin) binds the cycle to a session identity:
  capture the account id up front and verify it is still the configured account
  before applying merged values and before PUT — the same checks Swift's
  `HostedProfileSync.syncNow` already performs. A changed session aborts with no
  apply and no PUT.
- FR-06: Migrations are idempotent and lossless: running them twice is a no-op;
  a legacy Date/millis value converts to the same ISO day it previously
  exported (in the zone where it was set); unknown/malformed stored values fall
  back to the existing age→DOB→30 chain rather than crashing.

## Non-functional requirements

- NFR-01: Account stays optional; every path works fully signed-out and
  offline. No new telemetry.
- NFR-02: The `/api/v1/profile` document schema is unchanged — no server/client
  version coupling; older clients interoperate.
- NFR-03: Downgrade safety: reverting to the previous app build falls back to
  the mirrored Int age (documented degrade), never crashes.
- NFR-04: Byte-identical `.movabak` whitelist across Swift and Kotlin (same
  canonical key + JSON kind), per the repo parity contract.

## Scope and out of scope

In scope: `Strand/Data/Profile.swift`, `Strand/Sync/ProfileDocument.swift`,
`Packages/WhoopStore` `BackupSettings.swift`, `android/…/ui/SettingsScreen.kt`
(`ProfileStore`), `android/…/data/BackupSettings.kt`, `android/…/sync/
ProfileDocument.kt`, `server/…/profile/{service,repository}` + tests on all
three. Out of scope (follow-up specs, named in the proposal): per-account
profile *namespaces* + pending/confirmed receipts (product-shaped work —
separate spec), Android exact-DOB picker UI, avatar sync (008).

## Existing reusable components

`ProfileStore` twins (UserDefaults / SharedPreferences) — the only persisted
surface being changed. `ProfileDateStamp` + `ProfileMerge` (Swift) /
`ProfileMerge` + `ProfileSync` (Kotlin) — reuse, don't fork. `BackupSettings` /
`BackupSettingsCodec` — whitelist + codec already unit-tested headlessly on
both sides. `UserProfileRepository` — add one locking read.

## Affected source files

- `Strand/Data/Profile.swift`, `Strand/Sync/ProfileDocument.swift`,
  `Packages/WhoopStore/Sources/WhoopStore/BackupSettings.swift`
- `android/app/src/main/java/com/mova/ui/SettingsScreen.kt` (ProfileStore),
  `android/app/src/main/java/com/mova/data/BackupSettings.kt`,
  `android/app/src/main/java/com/mova/sync/ProfileDocument.kt`
- `server/src/main/java/com/mova/server/profile/service/ProfileService.java`,
  `…/repository/UserProfileRepository.java`
- Tests: `StrandTests/`, `android/app/src/test/java/com/mova/{ui,data,sync}`,
  `server/src/test/java/com/mova/server/profile/`

## Dependencies on other features

None blocking. Consumes the unified-profile contract unchanged.

## Cross-platform parity plan

The DOB epoch-day/ISO helpers are pure — the Swift `ProfileDateStamp` twin is
compiled standalone and its stdout pasted as the Kotlin expected literal
(oracle pattern), plus the mirror Kotlin test. The `.movabak` whitelist is the
byte-identical contract: `profile.dateOfBirth` (string) added to both in the
same commit, verified by the existing codec tests extended with the new key.
Wire shape unchanged — `ProfileDocument` fields/timestamps identical.

## Measurable acceptance criteria

- AC-01: A stored DOB round-trips through `syncDocument` identically when the
  device timezone changes (test: format before/after a TZ override — same ISO).
- AC-02: First launch after upgrade converts a stored legacy instant/millis
  DOB to ISO without data loss; second launch is a no-op; a never-set profile
  keeps the age-30 path.
- AC-03: `.movabak` round-trip: new file carries exact DOB; restoring into a
  device with a different DOB yields the backup's DOB; restoring an age-only
  legacy file behaves exactly as before.
- AC-04: Two concurrent PUTs to `/api/v1/profile` with disjoint fields for one
  account leave both fields stored (integration test).
- AC-05: `ProfileSync.syncOnce` with a session that changes mid-cycle applies
  nothing and issues no PUT (unit test).
- AC-06: All pre-existing profile/backup/merge tests pass unchanged.

## Automated testing requirements

Swift: `StrandTests` DOB-migration + zone-stability + BackupSettings round-trip
cases; package tests for `BackupSettings`. Android: `ProfileStoreSyncTest`,
`ProfileStoreAgeMigrationTest`, `BackupSettingsCodecTest`, `ProfileMergeTest`
extensions. Server: `ProfileApiTest` concurrency case (needs Postgres per
`BaseIntegrationTest`). Kotlin signature-disposition parity entries for any
moved helpers.

## Manual validation requirements

Simulator/device: set DOB, change timezone, re-open Settings → same day shown;
upgrade-in-place keeps DOB. Server concurrency case against the test Postgres.

## Definition of Done

AC-01..06 verified, `Tools/check.sh` gates green, parity documented, PROGRESS
row updated. P0 UX items from the proposal (pending/confirmed receipts,
per-account namespaces) remain open as follow-up spec work — tracked here so
the scope boundary is explicit.
