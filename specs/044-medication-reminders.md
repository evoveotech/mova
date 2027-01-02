# 044 — Medication plan + privacy-safe reminders

> **Status:** IMPLEMENTING
> **Branch:** `devin/forge-unplanned-batch` · **Depends on:** none · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) (unplanned-features batch)

## Objective

A simple on-device medication plan: the user names a medicine, sets one or more daily times,
and gets a local reminder. The privacy property is the point — **the notification never names
the medicine** ("Time for your dose"), and tapping it opens the in-app Medications page where
the actual plan lives. The plan and the taken-dose log are ordinary syncable records, so they
follow a signed-in account; offline users keep the complete feature locally.

## User stories

- As a user, I add a medicine with times like 08:00 and 20:00 and get a reminder at those
  times — even with the app closed.
- As a user, nobody glancing at my lock screen learns what I take: the notification carries
  no medicine name, dose, or count.
- As a user, I mark a dose taken/skipped from the Medications page, and see recent adherence.
- As a signed-in user, my plan and dose log restore on a new device.

## Functional requirements

- FR-01: New tables, additive only — `medication` (id, deviceId, name, doseText, timesJson,
  weekdaysJson, startDay, endDay?, enabled, createdAt, updatedAt) and `medication_dose`
  (id, deviceId, medicationId, scheduledFor, takenAt?, status, createdTs) — GRDB v55 and Room
  48, additive at the next number on both, matching column order, schema-oracle pinned.
- FR-02: `timesJson`/`weekdaysJson` are the ONLY portable schedule encoding: JSON arrays of
  "HH:MM" local wall-clock times and ISO weekday numbers — plain strings/ints so the
  `.movabak` whitelist rule (Int/Double/String only) holds and the Kotlin decoder reads the
  same bytes.
- FR-03: Reminders are platform-scheduled local notifications. Notification title/body carry
  NO medicine name, dose, or count — a generic "Medication reminder / Time for your dose."
  Tap routes to the Medications page (deep-link id carries the medication id, which never
  leaves the device in the notification payload visible text).
- FR-04: Scheduling is a pure planner twin — `MedicationSchedule.nextOccurrences(times,
  weekdays, from, horizonDays)` → unix seconds — identical on both platforms, so iOS
  `UNCalendarNotificationTrigger` set and Android `AlarmManager`/WorkManager set fire at the
  same wall-clock instants. Rebuilt on plan change / launch; bounded horizon.
- FR-05: Dose records: `taken`/`skipped`/`pending` — scheduled instants materialize a pending
  dose the UI confirms; a taken dose stamps `takenAt`. Idempotent on (medicationId,
  scheduledFor).
- FR-06: Contracts: both tables join `SyncStreams.mutable` (Swift + Kotlin) AND
  `TableRegistry` + a `V22__medication.sql` Flyway migration on the server, plus the
  `.movabak` whitelist (`BackupSettings.swift` + `BackupSettingsCodec`) in the same PR —
  account users get sync; offline users lose nothing.
- FR-07: Deleting a medication cancels its scheduled notifications and keeps its dose history
  (honest record); disabling pauses reminders without deleting history.

## Non-functional requirements

- NFR-01: Reminder scheduling never runs on the strap path; rebuild work is O(#medications ×
  horizon), one-shot per change.
- NFR-02: No behavioural telemetry; dose events are user records, not analytics.
- NFR-03: Quiet-hours systems (DailyGuidance quiet hours) do NOT suppress a medication
  reminder — health-relevant reminders are exempt by design and say so.

## Scope and out of scope

In scope: tables, planner twin, platform scheduling, Medications page (list/add/edit/dose
mark) on iPhone classic + Neo + macOS + Android, contracts (sync + backup + server V22),
tests. Out of scope: refill tracking, interaction warnings, HealthKit/Health Connect
medication write-back, snooze-presets beyond the platform default, critical alerts
(entitlement).

## UI wireframe

```text
Medications
─────────────────────────────
 Metformin 500 mg      ● on
   08:00 · 20:00 — every day
   Today: ✓ 08:00   ○ 20:00
─────────────────────────────
 [+ Add medication]   notification preview:
 "Medication reminder — Time for your dose."
```

## Existing reusable components

- Notification plumbing: `NotificationPresenter`/`UNUserNotificationCenter` wrapper + tap
  routing (spec 030's daily-guidance notification is the direct precedent), Android
  `notif/` (`DailyGuidanceAlerts`, `ScheduledReportNotifier`, `GuidanceWakeup`).
- Store/DAOs + schema-oracle + migration-test patterns from specs 031/032.
- `SyncStreams`/`TableRegistry`/Flyway pattern (V21 is the immediate template).
- `BackupSettings` whitelist (both files) — new keys ride the same PR.

## Affected source files

- `Packages/WhoopStore/Sources/WhoopStore/Database.swift` (v55),
  `MedicationStore.swift` (new), `BackupSettings.swift`
- `Packages/StrandAnalytics/…/MedicationSchedule.swift` (new) + tests
- `android/.../data/WhoopDatabase.kt` (MIGRATION_47_48), `Entities.kt`, `MedicationDao.kt`
  (new), `BackupSettings.kt`, `analytics/MedicationSchedule.kt` (new)
- `Strand/Screens/MedicationsView.swift` (new) + mounts (classic/Neo/macOS);
  `Strand/System/NotificationPresenter.swift` (category + routing)
- `android/.../ui/MedicationScreen.kt` (new) + `notif/MedicationReminders.kt` (new)
- `Strand/Sync/SyncModels.swift`, `android/.../sync/SyncModels.kt`
- `server/.../sync/registry/TableRegistry.java`,
  `server/src/main/resources/db/migration/V22__medication.sql`
- `Strand/Resources/Localizable.xcstrings`, `android/.../res/values*/strings.xml`

## Cross-platform parity plan

Oracle: `Tools/MedScheduleOracle` — `nextOccurrences` over a fixture matrix (times × weekday
masks × `from` instants incl. a DST-adjacent date and month/year boundaries) printing the
occurrence list; stdout verbatim into `MedicationScheduleTest.kt`; mirror literals on Swift.
Table DDL is pinned by the existing schema-oracle suites on both stores and the server
migration's parity test precedent (V20/V21 pattern).

## Measurable acceptance criteria

- AC-01: Both stores migrate cleanly from their previous version; schema oracle + migration
  round-trip tests green.
- AC-02: `nextOccurrences` output is byte-identical across platforms for the fixture matrix.
- AC-03: A scheduled notification's user-visible text contains no substring of any
  medication name/dose — pinned by a test asserting the rendered payload.
- AC-04: Mark-taken is idempotent; disable stops future fires; delete keeps dose rows.
- AC-05: Both tables appear in `SyncStreams.MUTABLE`, `TableRegistry`, and the `.movabak`
  whitelist — verified by the existing contract tests + a `BackupSyncRoundTrip` case.

## Automated testing requirements

- `swift test` WhoopStore (migration + store tests) + StrandAnalytics (planner).
- `testFullDebugUnitTest` — `MedicationScheduleTest` (oracle), `MedicationDaoTest`,
  `MedicationMigrationTest`, `SchemaOracleTest`.
- Server `mvn test` — V22 migration + registry coverage (runs in CI; local compile-verified
  without Docker per established precedent).
- `StrandTests` — notification-payload privacy assertion + schedule rebuild test.

## Manual validation requirements

Device/emulator: add → reminder fires at the set time with the generic body → tap opens the
Medications page → mark taken → survives relaunch → sign-in sync carries plan to a second
install — recorded per platform in PROGRESS.md. (No BLE involvement.)

## Definition of Done

Both stores + contracts + planner twins + UIs landed; all automated gates green; privacy
assertion pinned in a test; server migration registered; PROGRESS.md updated.
