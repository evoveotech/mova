# 026 — Health Connect parity: deep history, delta sync, background sync

> **Status:** IMPLEMENTING
> **Branch:** `devin/026-health-connect-parity` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Bring the Android Health Connect lane to functional parity with the iOS `HealthKitBridge`: full-history reads (iOS reads all of Apple Health once granted; Android is capped to ~30 days pre-grant without `READ_HEALTH_DATA_HISTORY`), incremental/delta syncs (iOS re-reads only touched days via `HKQueryAnchor`; Android re-reads the whole window every sync), and true background sync (iOS gets hourly `enableBackgroundDelivery` wakes; Android deliberately had none). The on-device Room store stays authoritative and the strap path is never delayed — this only changes *how much* and *when* Health Connect data is pulled.

## User stories

- As a user, when I grant Health Connect access I get my full past history, not just the last ~30 days.
- As a user, periodic syncs are cheap — MOVA re-reads only the days that changed, not the whole window.
- As a user, I can opt in to MOVA syncing from Health Connect in the background so my data is current without opening the app.

## Product reference

iOS twin: `StrandiOS/Health/HealthKitBridge.swift` (anchor-based sync + hourly observer delivery + write-back). Prior deliberate decision being revisited: `AppViewModel.syncHealthConnectIfStale` comment ("we deliberately skip a true-background worker — it needs a sensitive background-health permission and is unreliable on Android 14+"). This spec keeps background sync **opt-in and default OFF**, so the previous default posture is preserved; the user now has the choice iOS users already have implicitly.

## Functional requirements

- FR-01 (history): declare `android.permission.health.READ_HEALTH_DATA_HISTORY` in the manifest and include it in every Health Connect **read-permission request** (Data Sources, onboarding, auto-sync enable). `connect-client:1.1.0-alpha07` has no constant for it; use the raw platform string. Denial degrades to the existing ~30-day window — never a failure.
- FR-02 (history): existing users who granted read permissions before this spec get asked exactly once — the permission is folded into the asked/unasked signature machinery (`unaskedPermissions` / `markPermissionsAsked`), not a one-off prompt.
- FR-03 (delta): after each successful import, persist a changes token (`ChangesTokenManager.getChangesToken`) keyed by the signature of the record-type set it was minted for. A category-selection change invalidates the token (next import is full).
- FR-04 (delta): on the next import, `getChanges` pages the token; upserted records are bucketed to local days via the existing `localDayKey` rules and the read window narrows to `[earliestTouchedDay.startOfDay, now]`. `changesTokenExpired`, a missing token, **any `DeletionChange`** (deletions carry ids only — a day cannot be derived), or an API error → full-window import and token re-baseline.
- FR-05 (delta): token is stored only after a *successful* import (the empty-result path counts). A failed import leaves the token so the next run sees the same changes again.
- FR-06 (background): manifest `READ_HEALTH_DATA_IN_BACKGROUND`; new opt-in toggle "Sync in background" (default OFF) under the existing auto-sync block in Data Sources. Enabling requests the permission; denial leaves the toggle off and is toast-surfaced like the writeback path.
- FR-07 (background): `HealthConnectSyncWorker` (WorkManager, `CoroutineWorker`) runs `HealthConnectImporter.import` on the user's chosen interval (`hcSyncHours`), guarded inside the worker on: auto-sync on AND background toggle on AND background permission still granted AND SDK available. No network constraint (HC is on-device); `requiresBatteryNotLow`. Scheduled at app start and whenever auto-sync/interval/background state changes; cancelled when auto-sync or background sync is turned off.
- FR-08 (background): a completed background pass stamps `MovaPrefs.setHcLastSync` so the Data Sources "Last sync" line reflects it.

## Non-functional requirements

- NFR-01: the strap BLE path and the hosted-sync worker are untouched; HC work must never block them (#1314 precedent).
- NFR-02: delta mode must write only days it re-read — no zero-fill/REPLACE semantics outside the touched window (hydration keeps its own 30-day windowed replace, unchanged).
- NFR-03: partial grants remain first-class (#150) — the delta and history machinery tolerate any subset granted.
- NFR-04: a `DeletionChange` always degrades to a full import rather than guessing the day — correctness over speed.
- NFR-05: background sync is strictly opt-in, default OFF, and the worker no-ops when its permission was revoked — never crashes or retries loudly.

## Scope and out of scope

In scope: `android/app/src/main/AndroidManifest.xml`, `com.mova.ingest.HealthConnectImporter`, new `com.mova.sync.HealthConnectSync{Worker,Scheduler}`, `MovaPrefs`, `AppViewModel`, `DataSourcesScreen`, `OnboardingScreen`, `MetricSourceAccess` (if it composes request sets), `MovaApplication` (worker scheduling), `res/values*/strings.xml`, new JVM tests under `android/app/src/test/java/com/mova/`.

Out of scope: Health Connect **write-back** changes (already shipped); iOS changes (the bridge already has all three behaviours); server/hosted sync; Play health-apps declaration paperwork (noted for release, not code); a recordId→day ledger for granular deletion handling (FR-04's full-import fallback covers it); Samsung Health GDPR file import (separate lane).

## Existing reusable components

- `HealthConnectImporter.import` — single read+aggregate+write pass already parameterised by `TimeRangeFilter`; delta narrows the filter rather than duplicating the pass.
- `localDayKey` / `recordTypesFor` / `readableRecordTypes` / permission-signature machinery — reused as-is.
- `SyncWorker` + `SyncWorkerScheduler` (`com.mova.sync`) — the periodic-worker + unique-work pattern to mirror.
- `MovaPrefs.hcAutoSync` / `hcSyncHours` / `setHcLastSync` — existing toggles the worker reuses.
- `MovaApplication.repository` / `deviceRegistry` / `ProfileStore.from` — the wiring the worker needs without a ViewModel.

## Affected source files

- `android/app/src/main/AndroidManifest.xml` — two `uses-permission` lines.
- `android/app/src/main/java/com/mova/ingest/HealthConnectImporter.kt` — `HISTORY_PERMISSION`, `requestPermissionsFor`, asked/unasked folding, changes-token plumbing + window narrowing.
- `android/app/src/main/java/com/mova/sync/HealthConnectSyncWorker.kt` — new.
- `android/app/src/main/java/com/mova/sync/HealthConnectSyncScheduler.kt` — new.
- `android/app/src/main/java/com/mova/ui/MainActivity.kt` (`MovaPrefs`) — `hcBackgroundSync` pref + token keys.
- `android/app/src/main/java/com/mova/ui/AppViewModel.kt` — `setHcBackgroundSync`, scheduling hooks.
- `android/app/src/main/java/com/mova/ui/DataSourcesScreen.kt` — background toggle + `requestPermissionsFor` swap.
- `android/app/src/main/java/com/mova/ui/OnboardingScreen.kt`, `MetricSourceAccess.kt` — `requestPermissionsFor` swap.
- `android/app/src/main/java/com/mova/MovaApplication.kt` — `scheduleIfEnabled` at process start.
- `android/app/src/main/res/values*/strings.xml` — new toggle strings in all shipped locales.
- `android/app/src/test/java/com/mova/ingest/HealthConnect*Test.kt` — new pure-helper tests.

## Dependencies on other features

None in-repo. Release note: `READ_HEALTH_DATA_HISTORY` and `READ_HEALTH_DATA_IN_BACKGROUND` need entries in the Play health-apps declaration when the Android app is store-submitted — sideload builds are unaffected.

## Cross-platform parity plan

No stored value or computed result crosses platforms — the Room tables, day keys, and rows written are unchanged. Behavioural parity is the point: iOS already reads full history, deltas by anchor, and syncs in the background. Pure helpers that ARE mirrored in spirit (day-window narrowing) are JVM-tested on the Kotlin side; no Swift twin exists to oracle because HealthKit handles those mechanics in-framework.
