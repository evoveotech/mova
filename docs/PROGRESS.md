# PROGRESS.md — spec implementation tracker

One row per spec; append a dated entry to the log when status, evidence, or next
action changes. Status vocabulary: DRAFT / IMPLEMENTING / IN REVIEW / ACCEPTED /
BLOCKED (see [`DEVELOPMENT.md`](DEVELOPMENT.md) §"Status honesty").

| Spec | Branch | Status | Automated checks | Manual / hardware validation | Reviewer | Next action |
|------|--------|--------|------------------|------------------------------|----------|-------------|
| [001 Polar PMD live source](../specs/001-polar-pmd-live-source.md) | `devin/001-polar-pmd-live-source` (landed via `3fd1cd3106`) + gate fix on `devin/001-polar-pmd-gate` | IN REVIEW | `swift test` PolarProtocol 32/32 (incl. `hrContribution` gate parity pin); `compileFullDebugKotlin` + `testFullDebugUnitTest` green; xcodebuild macOS app build green | — pending (needs OH1/Verity strap; PPI flag polarity + 0xF0 layout unconfirmed) | Pending (PR #2410) | Review + merge gate-pin PR; hardware validation on a PPI-capable Polar |
| [002 Fitbit / Google Health import](../specs/002-fitbit-google-health-import.md) | — | DRAFT | — | — | — | Spec review; Fitbit Web API sunsets Sept 2026 — confirm Google Health API surface |
| [003 Garmin deep data](../specs/003-garmin-deep-data.md) | — | DRAFT | — | — | — | Spec review |
| [004 Amazfit / Zepp deep streams](../specs/004-amazfit-zepp-deep-streams.md) | — | DRAFT | — | — | — | Spec review; key-paste UX precedent exists in Huami lane |
| [005 Xiaomi live BLE](../specs/005-xiaomi-live-ble-sync.md) | — | DRAFT | — | — | — | Spec review; protobuf-v2 re-derive is the big lift |
| [006 Oura BLE shipping](../specs/006-oura-ble-shipping.md) | — | DRAFT | — | — | — | Spec review; inventory remaining drain/activity gaps vs OURA_PROTOCOL.md |
| [007 Profile prefill](../specs/007-profile-prefill.md) | — | DRAFT | — | — | — | Spec review; depends on unified-profile follow-through |
| [008 Avatar sync](../specs/008-avatar-sync.md) | — | DRAFT | — | — | — | Spec review; server migration + upload path design |
| [009 Per-strap calibration sync](../specs/009-per-strap-calibration-sync.md) | — | DRAFT | — | — | — | Spec review; blocked on strap-identity design |
| [010 E2E encryption](../specs/010-e2e-encryption.md) | `devin/010-e2e-encryption` | IN REVIEW | `Tools/check.sh --skip server` all legs green: source-hygiene, i18n diff gate (sync_e2e keys × 11 Android locales + 21 xcstrings keys × 12), tools-python, Android `compileFullDebugKotlin` + `testFullDebugUnitTest` (incl. `SyncCryptoOracleTest` vs `Tools/E2eCryptoOracle` stdout — caught SunJCE PBKDF2 7-bit masking, fixed with manual PBKDF2 over `javax.crypto.Mac`), macOS `xcodebuild` + StrandTests (incl. `SyncCryptoTests` 7/7), parity-governance (twin refs paired — 0 new findings), compliance-guard. Server `mvn compile`/`test-compile` green | `server` leg cannot run locally — no Docker daemon for ephemeral Postgres 16; `E2eApiTest` (MockMvc) is compile-verified only, runs in CI. Opt-in/lock/phrase UI + dual-channel pull not exercised on device/emulator — verified at source level only | Pending | FR-01 recovery phrase (16 words, PBKDF2 → KEK → wraps DEK); FR-05 opt-in anytime, no purge — dual-channel pull keeps pre-E2E plaintext history; locked accounts emit zero plaintext sync (sentinel error); share viewer labels `e2e: true` state |
| [041 Whole-history rescore on formula change](../specs/041-formula-version-rescore.md) | `devin/forge-unplanned-batch` | IMPLEMENTING | Kotlin↔Swift byte-identical `Tools/FormulaOracle` stdout → `FormulaRescorePolicyTest` (Kotlin) + `FormulaRescorePolicyTests` (Swift mirror); `testFullDebugUnitTest` green (6450); `xcodebuild` Strand (macOS) build green; launch rescore seam wired both sides (`runHistoryRepairIfNeeded` + `AppViewModel`/`MovaPrefs`) | Not exercised on device/emulator — launch pass runs at next cold start; verified at source + unit level only | Pending | Commit + PR; cold-start rescore pass on device |
| [042 Strong + FitNotes lifting importers](../specs/042-lifting-import-strong-fitnotes.md) | `devin/forge-unplanned-batch` | IMPLEMENTING | `swift test` StrandImport 33/33 (incl. Strong + FitNotes mirror pins); Kotlin↔Swift byte-identical `Tools/LiftingOracle` stdout → `LiftingImporterSwiftOracleTest`; `compileFullDebugKotlin` + `testFullDebugUnitTest` green; `xcodebuild` Strand (macOS) build green; i18n diff gate green (unit-choice dialog key × 11 locales + xcstrings) | Not exercised on device/emulator — Strong unit prompt + import walkthrough verified at source level only | Pending | Commit + PR; import walkthrough on device (Strong CSV with no unit named → dialog) |
| [043 Universal one-line Log sheet](../specs/043-universal-log-sheet.md) | `devin/forge-unplanned-batch` | IMPLEMENTING | Kotlin↔Swift byte-identical `Tools/QuickLogOracle` stdout → `QuickLogParserTest` (Kotlin) + `QuickLogParserTests` (Swift mirror); `testFullDebugUnitTest` green; `xcodebuild` Strand (macOS) build green; i18n diff gate green | Not exercised on device/emulator — card + sheet verified at source level only. Caveat: journal `note` rows have no read surface today — the write lands in the `journal` table (synced/exported/AI-readable) per FR-04 but nothing renders notes yet | Pending | Commit + PR; sheet walkthrough; decide whether notes need a visible surface |
| [044 Medication plan + privacy-safe reminders](../specs/044-medication-reminders.md) | `devin/forge-unplanned-batch` | IMPLEMENTING | GRDB v57 + Room 49→50 (`medication`/`medicationDose`) + `schema_oracle.json` realigned + committed `50.json` (`MedicationMigrationTest` green); Kotlin↔Swift byte-identical `Tools/MedScheduleOracle` stdout → `MedicationScheduleTest` + `MedicationScheduleTests` (incl. `weekday-garbage` NSNumber-bool catch — strict `JSONDecoder` scalars); WhoopStore `MedicationStoreTests` 7/7; `MedicationDaoTest` + `MedicationRemindersTest` (Robolectric payload-copy pin: generic text, no med name) + `MedicationReminderTests` (StrandTests `plannedInstants` seam); sync contracts both platforms (sync table count now 44 post-merge) + server `V25__medication.sql` (`mvn compile` green); `compileFullDebugKotlin` + `testFullDebugUnitTest` green; `xcodebuild` Strand (macOS) build green; **StrandTests 2415/0 failures; MOVAiOS build green; server leg 135/135 green; `Tools/check.sh` ALL GATES PASSED**; i18n diff gate green (53 keys × 11 Android locales + 51 keys × 12 xcstrings locales incl. zh-Hant) | Reminder fire + tap routing not exercised on device — payload copy + `plannedInstants` pinned by tests only | Pending | Commit + PR; on-device reminder fire → tap → Medications landing |
| [040 Web read-only dashboard](../specs/040-web-dashboard.md) | `devin/040-web-dashboard` | IMPLEMENTING | — | — | Pending | Chart SQL extracted into shared `UserChartsService`; `/api/v1/me/*` user-JWT-scoped; `me.html` served sign-in → sessionStorage-only tokens → Chart.js dashboard; E2E accounts get the labeled-truncation note; `MeDataApiTest` compile-verified (runs in CI) |
| [035 Per-stream sync status surface](../specs/035-sync-status-surface.md) | `devin/035-sync-status-surface` | IN REVIEW | `Tools/check.sh` all legs green: source-hygiene, i18n diff gate (11 new keys × 11 locales), tools-python, Android `assembleFullDebug` + `testFullDebugUnitTest` (incl. `SyncStreamStatusTest` + `SyncStreamSwiftOracleTest` vs `Tools/SyncStatusOracle` stdout), macOS `xcodebuild` + StrandTests 2369 (incl. `SyncStreamStatusTests` 4/4) | Not exercised on device/emulator — disclosure, chips, and attention rows verified at source level only; Android mutable `pending` never asserts (documented asymmetry, mutables re-upload each pass) | Pending | Committed `77e55e295d`, merged to main `d2dc13ad02` (local, unpushed); device/emulator walkthrough of stream section on a signed-in account |
| [039 Coach / partner read-sharing](../specs/039-read-sharing.md) | `devin/039-read-sharing` | IN REVIEW | `Tools/check.sh --skip server` all legs green: source-hygiene, i18n diff gate (share_link keys × 11 Android locales + 14 xcstrings keys × 12), tools-python, Android `assembleFullDebug` + `testFullDebugUnitTest`, macOS `xcodebuild` + StrandTests, parity-governance (share fns paired via twin refs — 0 new findings), compliance-guard. Server `mvn compile`/`test-compile` green | `server` leg cannot run locally — no Docker daemon for ephemeral Postgres 16; `ShareApiTest` (6 MockMvc tests: lifecycle, owner-scoping, 404/410, auth) is compile-verified only, runs in CI. Share card + `shared.html` viewer not exercised live — verified at source level only | Pending | Token in URL fragment (never hits access logs/Referer); stored sha256-only, returned once; public read scoped to owner via `TenantContext` + RLS; per-IP rate-limit bucket |
| [038 Server-side .movabak backup slot](../specs/038-movabak-slot.md) | `devin/038-movabak-slot` | IN REVIEW | `Tools/check.sh` green on every leg runnable locally: source-hygiene, i18n diff gate (server_backup keys × 11 locales + 25 xcstrings keys × 12), tools-python + parity-governance (4 platform_specific dispositions for the Kotlin export refactor), Android `assembleFullDebug` + `testFullDebugUnitTest`, macOS `xcodebuild` + StrandTests, compliance-guard. Server `mvn compile`/`test-compile` green | `server` leg could not run locally — no Docker daemon for the ephemeral Postgres 16, so `BackupApiTest` (6 MockMvc tests) is compile-verified only and must run in CI or with `docker start mova-pg`; restore/upload/delete paths not exercised on device/emulator — verified at source level only | Pending | Honest-UX caption states MOVA holds the keys (not E2E); sha256 verified pre-upload server-side (422 on mismatch) and pre-restore client-side |
| [037 Guided device migration / reinstall restore](../specs/037-guided-restore.md) | `devin/037-guided-restore` | IN REVIEW | `Tools/check.sh` all legs green: source-hygiene, i18n diff gate (sync_restore keys × 11 locales both sides), tools-python, Android `assembleFullDebug` + `testFullDebugUnitTest` (incl. `RestoreProgressTest` 3/3), macOS `xcodebuild` + StrandTests 2372 (incl. `RestoreProgressTests` 3/3) | Not exercised on device/emulator — restore-stage card, poll loop, and metered line verified at source level only; shared `RestoreProgress` snapshot written by `SyncCoordinator` covers scheduler/WorkManager passes as well as sign-in kicks | Pending | RestoreStageCard covers the onboarding path; already-signed-in reinstall edge routes via `hasLocalHistory` probe (keychain-survives-reinstall on iOS) |
| [021 Today visual parity](../specs/021-today-visual-parity.md) | `devin/021-today-visual-parity` | IMPLEMENTING | `Tools/check.sh --quick` green; `assembleFullDebug` + `testFullDebugUnitTest` green; `xcodebuild` MOVAiOS + Strand builds green; targeted StrandTests pass; widget rings shrink-to-column | Not exercised on device (UI states verified at source level only) | Pending | Device walkthrough of AC-01..AC-08 both designs; commit + PR |
| [022 Profile continuity](../specs/022-profile-continuity.md) | `devin/022-profile-continuity` | IMPLEMENTING | `Tools/check.sh` all gates green: server 104 tests incl. PUT row-lock concurrency (RED-proven), Android `testFullDebugUnitTest` green incl. `ProfileSyncSessionTest` + `ProfileStoreAgeMigrationTest`, app-build incl. StrandTests 2304 (`ProfileStoreDobMigrationTests` 6/6), WhoopStore `BackupSettingsTests` 14/14 | Upgrade/reinstall DOB preservation not exercised on device; FR-02 pending-ack UX + FR-03 account scoping not yet implemented | Pending | Commit civil-DOB slice; remaining phases (pending marker UI, sign-out scoping, release gate) per spec |
| [023 Quiet workout detection and 24-hour review](../specs/023-auto-detect-confirm-relabel.md) | `devin/023-auto-detect-relabel` | IMPLEMENTING | `Tools/check.sh` all gates green: parity ratchet 0 errors (incl. `out_of_scope_twin` disposition for `mergeStepByTs`), tools-python 328 tests, i18n diff gate, Android `compileFullDebugKotlin` + `testFullDebugUnitTest`, macOS `xcodebuild` + StrandTests (`DetectedWorkoutReconciliationTests` 6/6), StrandDesign `swift test` 147 | Not exercised on device; Auto classifier accuracy unvalidated on hardware (per-sport gate per spec) | Pending | Commit; device walkthrough of review shelf/Auto consent; per-sport validation before enabling classifier profiles |
| [025 Source-first onboarding and More/Settings fixes](../specs/025-source-first-onboarding.md) | `devin/025-source-first-onboarding` | IMPLEMENTING | `compileFullDebugKotlin` + `testFullDebugUnitTest` green (incl. `SyncOAuthTest` 9/9); `xcodebuild` MOVAiOS + Strand (macOS) builds green; `Tools/i18n_audit.py --ci origin/main` green + echo baseline ratcheted down | Not exercised on device/emulator — AC-01..AC-04 navigation + consent flows verified at source level only; Google OAuth not exercised end-to-end (needs a baked client ID + device) | Pending | Commit; device walkthrough of the four source paths (health-only / band / both / neither), partial HC grants, entitlement-missing iOS build, real Google sign-in round-trip |
| [026 Health Connect parity](../specs/026-health-connect-parity.md) | `devin/026-health-connect-parity` | IMPLEMENTING | `Tools/check.sh` all gates green (source-hygiene, i18n-coverage, tools-python, android `compileFullDebugKotlin` + `testFullDebugUnitTest` incl. `HealthConnectDeltaSyncTest` 4 + `HealthConnectPermissionCategoryTest` 13, parity-governance with 11 new reviewed dispositions, compliance-guard) | Not exercised on device/emulator — changes-token probe, history + background permission prompts, and worker scheduling verified at source level only | Pending | Commit; device walkthrough: history grant unlocks pre-grant history, delta narrowing on second sync, worker fires + stamps last-sync; Play health-apps declaration for the two new permissions at store submission |
| [033 Fasting-window surface](../specs/033-fasting-surface.md) | `devin/033-fasting-surface` → `epic/forge-port` | IMPLEMENTING | `swift test` StrandAnalytics (FastingTimerTests mirror-oracle + store-orchestration incl. device-scoping + stop-drops-sub-minute); Kotlin↔Swift byte-identical `Tools/FastingOracle` stdout → `FastingSwiftOracleTest`; `testFullDebugUnitTest` green (FoodStoreTest fasting fakes + store tests); `xcodebuild` Strand + MOVAiOS; `compileFullDebugKotlin`; i18n diff gate (14 Apple keys × 12 locales + Android `fast_*` keys × 11 locales); parity ledger refreshed (4 new dispositions; `fastingWindow(id)` ported then cut under `test-only-callsite` — the fork's `fastingWindow` was a row decoder, not a fetch-by-id, spec amended) | iOS Neo walkthrough 2026-12-29: Start fast → "Fasting since" + live elapsed → length menu set 16h (persisted across backgrounding) → log meal → meal-prompt appears → "Keep fasting" keeps it running → End fast → "Fasted 0 h 01" + range row + delete w/ confirmation. iOS Neo sim 2027-01-01 (seeded): live "Fasting since" card (16h length, countdown to target, "End fast") + completed "Fasted 16 h 15" row render; macOS: Food page + fasting card render, start/end verified (sub-minute fast correctly dropped); Android untested | Pending | Classic + Android fasting loop; exercise the meal-prompt "end" path + target-length re-bank on device |
| [032 Food log — spec A: manual entry](../specs/032-food-log.md) | `devin/032-food-log` → `epic/forge-port` | IMPLEMENTING | `swift test` WhoopStore (FoodLogStoreTests 10/10) + StrandAnalytics (FoodLogTests mirror-oracle); Kotlin↔Swift byte-identical `Tools/FoodOracle` stdout → `FoodSwiftOracleTest`; `testFullDebugUnitTest` green (FoodStoreTest 10/10, `BackupSyncFileIoTest.foodTablesCountAsBackupContent`, `DeviceRegistryTest` caught the spec-031 `bodyWeightEntry` delete-all gap); StrandTests `BackupSyncRoundTripTests.testFoodTablesSurviveTheBackupRoundTrip` (real `.movabak` round-trip); `xcodebuild` Strand + MOVAiOS; i18n diff gate (19 Apple keys × 12 locales + Android `food_*` keys × 11 locales); parity ledger refreshed (18 new dispositions; `LogicalDay.days`/`keys` ported then cut under `test-only-callsite`) | iOS Neo walkthrough 2026-12-29: found Food tile missing from Neo `MorePage` (fixed `d9a806a5f3`). Add entry (name + 650 kcal, Dinner group + totals update), edit sheet (all fields + meal dropdown + Delete entry), entry persists. iOS Neo sim 2027-01-01 (seeded): day totals + meal groups + note render; day-nav across the 04:00 boundary verified — a 3:30 AM "Midnight yoghurt" snack correctly lands under Yesterday; `BackupSyncRoundTripTests` 14/14 re-run green on the merged tree incl. `testFoodTablesSurviveTheBackupRoundTrip`; macOS: Food page renders w/ day nav + totals + add affordance; Android untested | Pending | Classic + Android walkthrough |
| [031 Weight as a measurement series](../specs/031-weight-series.md) | `devin/031-weight-series` → `epic/forge-port` | IMPLEMENTING | `swift test` WhoopStore (BodyWeightStoreTests incl. schema-oracle index-order + `deviceScopedTables` coverage) + StrandAnalytics (WeightSeriesTests); Kotlin↔Swift byte-identical `Tools/WeightOracle` stdout → `WeightSeriesSwiftOracleTest`; `testFullDebugUnitTest` green (BodyWeightStoreTest 11/11 via fake-DAO, SchemaOracleTest); `xcodebuild` Strand + MOVAiOS; i18n diff gate (17 Apple keys × 12 locales + 23 Android keys × 10 locales, `weight_source_apple` marked untranslatable proper-noun); parity ledger refreshed (13 new dispositions; `currentWeight`/`latestBodyWeight`/`setTodayWeight` ported then cut under `test-only-callsite`, spec amended) | iOS Neo walkthrough 2026-12-29: found empty-state gap — weigh-in unreachable on Apple shells (Android renders the Weight row unconditionally); fixed via `WeightLogBlock` in both empty states (`1ef4432c4`). 75.0 kg weigh-in saved, "2026-12-29 · 75.0 kg ›" row persists, write-through to profile Settings confirmed. iOS Neo sim 2027-01-01 (seeded): union verified — manual weigh-in 73.5 kg shadows the same-day imported Apple Health reading 73.94 kg (manual wins), other days tagged "Apple Health", "Trend 74.8 kg" caption + Avg/Low/High over the union; macOS: union weight card renders (92.0 kg); Android untested | Pending | Classic + Android weigh-in flow |
| [030 Guidance delivery on Apple](../specs/030-guidance-delivery-apple.md) | `devin/030-guidance-delivery` → `epic/forge-port` | IMPLEMENTING | `swift test` StrandAnalytics (GuidanceNotificationPolicyTests + GuidanceQuietHoursTests 9/9 mirroring Kotlin literals incl. Berlin DST gap/overlap); StrandTests GuidanceDeliveryStoreTests 12/12 (opt-in stamps, quiet-hours snapshot, journal consumed/reserve/discardNight/restoreUnposted, wakeup store — caught a real `pending()` domain-merge bug); `xcodebuild` Strand + MOVAiOS; i18n diff gate (23 keys × 12 locales reusing Android `guidance_notifications.xml` for the 8 shared locales); parity ledger refreshed (new `platform_specific` civil-time dispositions + `out_of_scope_twin` for `com.mova.notif` twins) | iOS Neo walkthrough 2026-12-29: Daily guidance toggle ON in Automations → Alerts persists across terminate+relaunch; Fixed-hours editor saved 22:30→06:45 (date-spanning preview "Dec 29, 2026 at 10:30 PM → Dec 30, 2026 at 6:45 AM"); Follow-sleep-schedule falls back to saved fixed hours when no wake schedule; lock-screen preview line renders; no permission prompt — already authorized. iOS sim 2027-01-01 (seeded evidence, opt-in stamped pre-snapshot, due wakeup): REAL post verified end-to-end — `activateIfEnabled`→`takeDue`→evaluate→`.post`; request `mova.daily-guidance` ("Daily guidance / Open Today to see your recommendation.") delivered via UNUserNotificationCenter (DeliveredNotifications.plist) and journal claim `night.my-whoop=1798711591`/day 20819 reserved. Note: `UserDefaults(suiteName:)` reads suite plists in the app container's Library/Preferences, not device-global. Tap→Today routing code-verified (`NotificationPresenter.onDailyGuidanceTapped`→`router.openToday()`), not exercised — no tap injection; outside-window landing, quiet-hours gating on-device, BG wakeup, and toggle tap-target check remain hardware items | Pending | Tap→Today on hardware; outside-window leg; toggle tap target; BG wakeup |
| [029 Daily guidance on Apple](../specs/029-daily-guidance-apple.md) | `devin/029-daily-recommendations` → `epic/forge-port` | IMPLEMENTING | `swift test` StrandAnalytics (DailyRecommendationsTests 5/5 mirroring the Kotlin cases) + StrandImport (RecommendationImportEvidenceTests 5/5) + WhoopStore (RecommendationSessionStoreTests); Kotlin↔Swift byte-identical oracle (`Tools/RecommendationOracle` stdout → `DailyRecommendationsSwiftOracleTest` 1/1, incl. baseline values 61.1842/51.1892); StrandTests RecommendationSnapshotTests + GuidanceEvidenceTests; `xcodebuild` Strand + MOVAiOS; i18n diff gate (11 keys × 12 locales reusing Android `values-*/` strings) | iOS Neo walkthrough 2026-12-29 (partial): Today renders and the guidance card correctly withholds with zero evidence nights. iOS Neo sim 2027-01-01 (seeded snapshot equivalent to a WHOOP CSV import's evidence): card appears on Today — "Daily guidance · Consider allowing more time for sleep tonight. Sleep ending 2027-01-01 · 5h 0m asleep · 9h 0m estimated sleep need (WHOOP export)". This run FOUND+FIXED a real bug: `DailyGuidanceSection`'s pump `.task` never fired because its host `Group` renders empty until `result` is set — and `result` is only set by that task, so the card could never appear on any build. A zero-size `Color.clear` anchor inside the Group gives `.task` an appearance anchor; card evaluates and renders. Session-edit invalidation verified same run: flagging the last night's stored session `userEdited=1` drops it from `intactGuidanceNights` → card withholds with the "Not enough recent data for daily guidance" footnote. Notification leg OOS-01 by design | Pending | Classic + Android card-appear |
| [028 Training plans — scheduled-session thin slice](../specs/028-training-plan-slice.md) | `devin/028-training-plan-slice` → `epic/forge-port` | IMPLEMENTING | `Tools/check.sh` all gates green: GRDB v52 + Room 45 `scheduledSession` (schema_oracle both suites), `swift test` StrandAnalytics + WhoopStore (PlanScheduleTests + ScheduledSessionStoreTests), Android `compileFullDebugKotlin` + `testFullDebugUnitTest` (ScheduledPlanTest 6/6 + schema oracle), parity ratchet 0 errors (twin-claim pairs incl. Repository facade + `out_of_scope_twin`/`platform_specific` dispositions for DAO/Flow/init/enum-decode shapes), i18n diff gate (Apple 17 keys × 12 locales + Android `scheduled.xml` × 11 locale dirs), `xcodebuild` Strand + MOVAiOS | iOS Neo walkthrough 2026-12-29: program + exercise created in Lift Log → "Schedule…" context menu → ScheduleDaySheet (Mon-first) → Planned row → Skip ("Skipped" badge, Start removed) → "Put back on plan" → Move… ("Tomorrow · moved from Today" + Moved badge) → Mark done ("Done" badge, menu collapses to Remove) → Remove → section collapsed. iOS Neo sim 2027-01-01 (seeded): Lift Log "Planned" section renders scheduled sessions with derived Skipped/Done badges. Derived-done auto-reconcile unexercised (needs live session); macOS: Workouts page renders (Planned section mounts when scheduled); Android untested | Pending | Derived-done reconcile with a live session; classic + Android walkthrough; next: M3 proactive-insight rule |
| [027 Goal progress clarity](../specs/027-goal-progress-clarity.md) | `devin/027-goal-progress-clarity` → `epic/forge-port` | IMPLEMENTING | `Tools/check.sh` all gates green: parity ratchet 0 errors (8 twin-claim pairs + 4 platform_specific dispositions), i18n diff gate (36 keys × 11 locales), `swift test` WhoopStore + StrandAnalytics (GoalStoreTests + GoalProgressTests), Android `compileFullDebugKotlin` + `testFullDebugUnitTest` (GoalProgressTest + GoalPersistenceTest + schema oracle), `xcodebuild` Strand + MOVAiOS + StrandTests (M5 routability covers `NavItem.goals`) | iOS Neo walkthrough 2026-12-29: create (target 3) → pause ("Paused goals" + "Goal paused") → resume → edit target 3→5 (period boundary correct: current week stays "at least 3", new "Next week · at least 5" line) → delete w/ confirmation → empty state; counted/excluded disclosure renders ("Source: Workout history · Pacific/Auckland"). iOS Neo sim 2027-01-01 (seeded): week history read with workout data — "4 saved workouts counted" over Dec 28–Jan 3, per-workout rows incl. "HIIT · Jan 1 — not finished yet"; macOS: Goals page + Create goal render; Android untested | Pending | Classic + Android shell walkthrough |
| [034 Muscle map](../specs/034-muscle-map.md) | `devin/034-muscle-map` → `epic/forge-port` | IN REVIEW | `swift test` StrandImport (`MuscleWorkTests`) + WhoopStore (`LiftBodyMapTests` incl. bounds-in-unit-square catch, `LiftWindowSetsTests` real-DB); Kotlin↔Swift byte-identical `MuscleWork` oracle → `MuscleWorkTest`; `compileFullDebugKotlin` + `testFullDebugUnitTest` green (incl. `LiftBodyMapTest` twin-geometry); `xcodebuild` MOVAiOS + Strand (macOS) green; i18n diff gate green (14 new Apple keys × 11 locales + 39 Android keys × 11 locales); `doc_comment_lint` clean | iOS Neo sim 2027-01-01 (seeded): muscle figure renders — Front/Back toggle, Balance/Fatigue/Strength tabs, "Last 28 days", "50 of 50 sets attributed · 50 rated" coverage line; row drill-in unexercised; classic + Android untested | Pending | Classic + Android walkthrough; row drill-in; commit + PR |
| [036 Performance programme](../specs/036-performance-programme.md) | `devin/036-performance-programme` | IMPLEMENTING | Phase-1 implemented on both platforms: P0 (FR-01–04), P1 (FR-05–07), P2 (FR-09–11, FR-13–18) — see `tasks/todo.md` per-FR evidence. `xcodebuild` Strand + MOVAiOS green; StrandAnalytics 2077/2077; WhoopStore suite green; Kotlin `compileFullDebugKotlin` + `testFullDebugUnitTest` green (incl. Room v48/49 migration + schema-oracle realignment) | FR-09 (offload decode dedup) + FR-12 (alarm re-arm) need physical iPhone + strap BLE validation — iPhone offline | Pending | NFR-01 before/after measurements + AC-12 physical-device validation |

## Log

- 2027-01-02: FR-003 follow-up (unnumbered, `devin/metric-explanation-bindings`,
  stacked on `devin/ux-polish-batch`): ported the remaining Android
  explanation helpers (vital/sleep key maps, vital + workout reading
  contexts, weekly-digest metric map) and bound the "About {metric}"
  action across the surfaces Android already covers — workout detail
  header, charge-breakdown + readiness blocks, stress + daytime stress,
  hydration, health vitals (macOS + iOS Neo), all eight macOS sleep
  detail tiles, training-load form card, goals, weight tile, and the
  weekly digest's scale popover. 8 new catalog keys in all 12 locales
  (de/es/fr/pt-PT reused from Android's metric_explanations.xml).
  Strand build + StrandTests (2373) green; MOVAiOS build green.

- 2027-01-02: Product/UX polish batch (unnumbered, `devin/ux-polish-batch`):
  strap-locking firmware warning (50.43.1.0/50.43.2.0) on all three device
  surfaces; demo flavor now ships `MOVA-demo.apk` in releases and gates
  hosted sync off via `ENABLE_DEMO`; Dynamic-Type scaling for fixed-size
  StrandFont numerals + non-color cues on heat strips; unified
  metric-explanation registry + "About {metric}" sheet bound to every
  Explore detail (FR-003 parity with Android). App build + StrandTests
  (8 new) green on macOS; Kotlin full+demo compile and unit tests green.

- 2027-01-02 — Forge-unplanned batch branch (`devin/forge-unplanned-batch`): specs
  041–044 implemented end-to-end on both platforms — whole-history rescore on
  formula change, Strong + FitNotes lifting importers, universal one-line Log
  sheet, and medication plan + privacy-safe reminders (GRDB v57 / Room 50 /
  server V25; reminder payloads name no medicine; tap opens the in-app page).
  All analytic twins proven byte-identical via oracle tools (FormulaOracle,
  LiftingOracle, QuickLogOracle, MedScheduleOracle). Notable catches this batch:
  (a) `NSNumber(1) is Bool` silently dropped `1` from weekday arrays in the Swift
  medication planner — fixed with strict `JSONDecoder` scalars to match org.json;
  (b) AAPT2 strips edge whitespace, so a `" · until %1$s"` string had to move the
  join into code on both platforms; (c) the source-audit StrandTests host
  (`MOVA Staging`, ad-hoc signed) is app-sandboxed — file reads of repo sources
  sit behind a pending TCC Desktop-access prompt that must be approved on the
  host before `xcodebuild test` can finish; (d) `medication`/`medicationDose`
  are deviceId-keyed, so they had to join the delete-all-data fan-out
  (`deviceScopedTables` + the Kotlin DAO delete*/reKey* set) — the coverage
  tests caught the omission; (e) the parity ledger forced two honest cuts:
  Swift `medicationById` (no fire-time materialization on iOS) and Kotlin
  `isoWeekday` (`dayOfWeek` is already ISO). Final: **all `Tools/check.sh`
  legs green — StrandTests 2415/0, WhoopStore 680/0, Kotlin unit tests green,
  parity-governance 36/36, server 135/135, MOVAiOS build green.** Remaining:
  commit + PR.

- 2027-01-02: 010/035/036 and 037-040 cross-feature assessment, benchmark
  fixtures, local branch references and verification limits:
  [performance and sync assessment](PERFORMANCE_SYNC_ASSESSMENT.md).
  Status reads and step coverage improved without wire/schema changes. Both
  row coordinators defer sync on an unconfirmed encryption tier. No change
  to feature acceptance; cursor migration and device validation remain open.
- 2027-01-01 — Forge-port verification pass on the iPhone simulator (seeded via the
  DEBUG `AppleDemoSeeder` + `--demo-screen` harness): specs 027–034 Neo surfaces all
  render with real data (per-row notes in the table). Two notable outcomes:
  (a) **real bug found + fixed in spec 029** — `DailyGuidanceSection`'s evaluation
  `.task` was attached to a `Group` that stays empty until `result` is set, and
  `result` is only set by that task: the pump never started and the guidance card
  could never appear, on any build. A zero-size `Color.clear` leaf inside the Group
  gives `.task` an appearance anchor; the card now evaluates and renders. Android is
  unaffected (its pump runs unconditionally in composition); (b) spec 030 verified
  end-to-end — a real `mova.daily-guidance` notification posted through
  UNUserNotificationCenter inside the 07:00–13:00 window with the journal claim
  reserved. Harness notes: `UserDefaults(suiteName:)` reads suite plists in the app
  container's Library/Preferences (not device-global), `simctl privacy` does not
  grant notification authorization (a real Allow click was needed), and a stale
  location prompt was cleared via `launchctl stop com.apple.SpringBoard`.

- 2026-12-30 — Spec 034 muscle map in review: shared `LiftBodyMap` (normalised ellipse
  figure, Swift+Kotlin twins), `MuscleWork` attribution rollup (stored muscles →
  `MuscleAttribution` name-guess → unattributed), `liftWindowSets` window read; iOS
  `MusclesView` (Neo + classic, `TabRoute.muscles` into every tab stack, entries on
  Neo HealthPage tile + classic Health links) and Android `MusclesScreen` (Compose
  canvas, `Destination.Muscles`, Health Records & sources row). i18n: 14 Apple keys
  × 11 locales (Front/Back keyed as '…of body' — the bare 'Back' key is already the
  navigation word), 39 Android keys × 11 locales. All gates green; device walkthrough
  still pending.

- 2026-12-29 — Five-tab Forge bottom bar (`a62c15599c` on `epic/forge-port`):
  both shells now carry the upstream Forge tab set — Today · Training ·
  Sleep · Health · More — for all users (not gated behind the Neo/design
  toggles). iOS `RootTabView` rebuilt (Community folded into the More list;
  reselect-pop, per-tag `tabPaths`/`scrollTop`, day-swipe carve-out on
  Today, and iOS 26 auto-hide all preserved); Android `primaryTabs` +
  NavHost gain the same five with `More` as a real route. Per-tab accent
  tint (blue/orange/indigo/green/neutral) mirrors `ForgeColor.tabTint`.
  Verified: `xcodebuild` MOVAiOS, `testFullDebugUnitTest` (rewritten
  `BottomBarTabsTest`), `Tools/check.sh`, i18n baseline refreshed —
  and a `--demo-seed` screenshot on the iPhone 17 sim (iOS 26.5) showing
  the selected-today pill + tint. Android visuals unexercised (no adb
  device attached).
- 2026-12-30 — Living score rings port (`epic/forge-port`): the upstream
  "organic" score rings (wavy, breathing, glowing, motion-reactive) from
  `noop-upstream/main` `3780fb2544` ported to both platforms behind one
  binary toggle — `mova.livingRings` (default ON) plus subordinate
  `mova.livingRingsReactToMovement` — in classic and Neo Settings on both
  OSes. iOS: `OrganicScoreVisualModel`/`OrganicScorePreparation`/
  `OrganicScoreMotion`/`ChargeBand` into StrandDesign, renderer +
  `ScoreRing` fallback-closure wrapper in `Strand/Liquid`,
  `dashboardIsActive` env per tab, `LiquidMotion` organic filter.
  Android: `LivingScoreModel` (line-for-line Kotlin), `LivingScoreRing`
  Compose renderer (60fps `cappedFrameLoop`, `BlurEffect` on API 31+),
  `OrganicMotion` ref-counted sensor object. Wired at every 0–100/effort
  score ring (Today trio, Sleep, Coupled ×3, Health Vitality,
  Intelligence forecast, Stress, MetricExplorer, Workouts/Live effort);
  tiny chips and non-score vessels excluded. Verified: `swift test`
  StrandDesign 179/179, `xcodebuild` MOVAiOS, Kotlin golden-vector test
  3/3 (byte-identical geometry vs Swift at 1e-12), doc-comment + i18n
  legs of `check.sh`, `--demo-seed` sim screenshot shows the living
  rings. `testFullDebugUnitTest` blocked by uncommitted spec-034 WIP.
- 2026-12-29 — Device walkthrough (iPhone 17 sim, iOS 26.5, Neo shell) of specs
  027–033; per-spec results recorded in the table above. Two gaps found and
  fixed: the Food tile was missing from Neo `MorePage` (Food unreachable on the
  Neo shell — `d9a806a5f3`), and the weigh-in surface was unreachable on Apple
  shells' empty state (Android renders the Weight row unconditionally — fixed
  via `WeightLogBlock`, `1ef4432c4`). Notable residuals: `.energy` tile is also
  missing from Neo `MorePage` (predates spec 032); spec-030 Daily-guidance
  toggle needed a swipe to flip (verify tap target on hardware); specs 027
  week-history paging, 028 derived-done reconcile, 029 card-appear path, and
  030 notification post/routing remain unexercised pending WHOOP CSV data.
  macOS (MOVA Staging, same day): Food page + fasting card render, fast
  start/end verified (sub-minute fast correctly dropped per pinned semantics),
  Goals page + Create goal render, Apple Health union weight card renders
  (92.0 kg); Android shell untouched.
- 2026-12-29 — Spec 033 implemented on `devin/033-fasting-surface`: the
  fasting-window surface (F5-B) on the spec-032 `fastingWindow` table. Pure
  `FastingTimer` twins (status / stop / noteMeal / answer / ended window,
  byte-identical via `Tools/FastingOracle`), `FastingStore` (GRDB) +
  `FoodDao` fasting ops (Room) with `mova-fasting` device id, noteMeal hooks
  in `logFood`/`updateFood`, fasting card on the Food page all three shells,
  delete + end-fast dialogs, i18n complete. `fastingWindow(id)` cut under
  `test-only-callsite` (the fork never had a fetch-by-id — only a row decoder).
- 2026-12-29 — Spec 032 implemented on `devin/032-food-log`: the food-log spec-A
  slice (manual entry — name, kcal, timestamp, optional macros + note) ported
  fork→MOVA on both platforms. GRDB v54 + Room 47 `foodEntry`/`fastingWindow`
  (schema-oracle pinned), FoodStore DAO twins with 04:00 logical-day bucketing,
  metricSeries re-bank under `food-log`, TableRegistry + sync registration,
  Flyway V21, per-day Food page on classic/Neo (shared `FoodView`) + Android
  `FoodScreen`, device-scoped delete-all coverage (which caught spec 031's
  missing Kotlin `bodyWeightEntry` fan-out), `.movabak` round-trip tests both
  sides, i18n complete. Fasting-window UI is spec B by design.
- 2026-12-28 — Post-merge follow-ups: jjwt 0.12.6 → 0.13.0 with the `zip`/`enc`/`key`
  parser collections cleared at all three sites (JwtService, AdminJwtService,
  OAuthTokenVerifier) — CVE-2026-142242's unbounded JWE decompression is unpatched
  upstream, so compressed/encrypted tokens now fail UnsupportedJwtException
  pre-decompression (JwtCompressionRejectionTest proves it); the Dependabot
  alerts stay open until a patched release exists (dismiss as "not used" once
  this lands). Thai `terms_attest_liability` rewritten — the merged string had
  dropped the "not a medical device/advice" clause and garbled the liability
  wording. zh-Hant native pass: 64 Strand catalog keys ported from zh-Hans via
  OpenCC s2twp with Taiwan phrasing (the medical-safety disclaimer stays
  deliberately untranslated per its catalog comment — needs a human native
  speaker). TodayView sparklines switched to `sparkValuesExplore` so strap-only
  installs draw the computed DailyMetric fallback instead of blank tiles
  (parity with resp_rate and Android's rememberTrendWindow). Still open —
  maintainer calls, tracked in #2387: real-device walkthrough (BLE pairing,
  Google OAuth round-trip, entitlement-missing iOS build), legal review of the
  merged 2-toggle terms attestation, trademark check on the v6 icon, native
  zh-Hant review of the medical-safety disclaimer.

- 2026-12-28 — Spec 025 follow-ups: the app icon is now the "M-pulse heart", drawn from
  geometry by `Tools/make_icon.py` into every iOS, watchOS, macOS and Android slot plus the
  in-app `BrandMark`; iOS gains dark and tinted variants, and the icon picker's second choice
  is a real dark icon. The Terms gate's four attestations are merged into two with the
  English wording unchanged. Icon verified on the iPhone 17 / iOS 26.5 simulator home screen;
  not checked on Android or Watch hardware. The merged Terms still need legal review.

- 2026-12-28 — Spec 025 FR-03b closed on both platforms: the account step
  (data-residency choice, optional, ahead of the band path) now exists on Android
  as `AccountStep` in `OnboardingScreen.kt` — explainer two-storage-stories card,
  signed-in card, pared email auth card, OAuth card, "continue without an
  account" note — making both wizards the same 9 steps (the earlier 8-vs-9 gap is
  gone). Android also gains Google OAuth: `GoogleSignInCoordinator` (PKCE +
  Custom Tab + `OAuthRedirectActivity`, twin of the iOS coordinator), a shared
  `SyncOAuthSection` card now used by both the onboarding step and
  `SyncAccountScreen`, and `SyncHttpClient.oauth`/`signInWithOAuth` posting
  `/api/v1/auth/oauth`; the server verifies the ID token against its single
  `mova.oauth.google-client-id` audience, so `MOVA_GOOGLE_CLIENT_ID` (build
  config) must match — with none baked the button hides. `SyncAuthManager` also
  gained the iOS-style baked `MOVA_DEFAULT_SYNC_URL` (baked wins over stored;
  server card goes read-only). Shared `SyncField`/`AttestRow` extracted to
  `SyncFormFields.kt`. 12 new keys × 10 locales; `SyncOAuthTest` (9 tests)
  covers the auth-URL contract, PKCE S256, JWT decode, and the oauth payload.

- 2026-12-28 — Spec 025 implemented on `devin/025-source-first-onboarding`: the onboarding
  source decision now precedes Bluetooth/wear priming on both platforms (new
  ChooseSource page/step, no brand preselected; Health Connect and "no wearable" skip
  the whole band path in both directions). iOS gains a live Apple Health source
  (`requestAuthorization` + first `sync` via the existing `HealthKitBridge`,
  `#if os(iOS)` — macOS keeps the three non-health options); Android reuses
  `HealthConnectImporter`'s grant-recovery + ask-once machinery for consent and first
  read. iOS Neo More pins the account card and a Connections row, adds a labeled
  Settings tile, and demotes/renames the character card to "Your companion" /
  "Change companion"; Android More pins DataSources/HostedSync/Settings above the
  collapsible groups; the signed-in account row no longer claims "syncing".
  Band-path iOS users get the live Apple Health offer again on the Import step
  (FR-08). 17 new catalog strings translated into all 11 shipped locales;
  "Health Connect" added to the i18n echo brand list.

- 2026-12-28 — Spec 025 wizard trimmed 14 → 8 steps on both platforms (FR-03a):
  Welcome → Choose source → Band prep → Pair → Bonded → Profile → Import →
  Notifications. Bluetooth priming and wear/wake merged into one BandPrep page;
  What-it-does, Expectations, Appearance, the iOS Account step and the Done page
  removed (the iOS sideload/re-sign note survives as a Welcome footnote; the last
  step's CTA is "Enter MOVA"). Cutting the iOS account step also resolves the
  Android parity gap by removal — both wizards are now the same 8 steps. Rebuilt
  and reinstalled on iPhone 17 / iOS 26.5 simulator for manual walkthrough.

- 2026-12-28 — Spec 026 implemented on `devin/026-health-connect-parity`: three iOS-parity
  gaps closed on the Android Health Connect lane. (1) `READ_HEALTH_DATA_HISTORY` is
  declared and folded into every read-permission request (`requestPermissionsFor`), so a
  grant reaches back past the ~30-day pre-grant cap; it stays out of `permissionsFor`,
  which doubles as the "anything granted" check, and the asked-set machinery prompts
  existing installs exactly once. (2) `import()` now deltas: a stored changes token —
  keyed by a signature of the record-type set — is paged via `getChanges`, upserts narrow
  the read window to the earliest touched day (padded one day for offset slack), zero
  changes skip the read pass entirely, and any `DeletionChange` / expired token /
  signature mismatch / API failure reverts to the full window and re-baselines. (3)
  Opt-in "Sync in background" toggle (default OFF) in Data Sources → Health Connect
  requests `READ_HEALTH_DATA_IN_BACKGROUND` and arms `HealthConnectSyncWorker`
  (WorkManager, battery-not-low, no network constraint — HC is on-device) on the user's
  chosen interval; the worker re-checks both toggles + the grant inside and stamps
  `hcLastSync`. connect-client alpha07 notes: the token API lives on `HealthConnectClient`
  directly (no manager), `IntervalRecord`/`InstantaneousRecord` are internal (per-type
  `when` instead), and `READ_HEALTH_DATA_HISTORY` has no constant (raw string). 2 new
  catalog strings translated into all 10 shipped locales.

- 2026-12-26 — Spec 023 implemented on `devin/023-auto-detect-relabel`: unsolicited popup
  cards retired on all platforms; Workouts gains a "Last 24 hours" review shelf
  (user-opened, per-item dismiss/save with sport picker, expiry from activity end);
  tri-state detection mode (Off / Review / Let MOVA save) replaces the boolean toggle
  with legacy-pref migration; `.movaAuto`/`MOVA_AUTO` provenance so auto- and
  review-saved rows tombstone on delete; overlap-matched dismissal via pure
  `AutoWorkoutDetector.isSuppressed` twin (oracle-tested); 7 life-activity catalogue
  entries (Sex, Commuting, Housework, Yard work, Dog walking, Ice bath, Sauna) with
  icons + 12-locale display translations.

- 2026-12-26 — Spec 023 adds optional sport classification and automatic saving alongside
  manual 24-hour review. Pending and saved records have distinct database lifetimes. Draft only.

- 2026-12-26 — Spec 023 revised after reports of suggestions on waking and routine walks.
  Proposed user-opened review, expiry from activity end and permanent user-confirmed workout
  history. No implementation or detector accuracy evidence yet.

- 2026-12-24 — Neo iPhone design ported from upstream noop#3005 on
  `devin/ios-neo-redesign` (not a numbered spec — a design port). Runtime toggle
  `NeoDesign.enabled` (`mova.neoDesign`, default ON, iOS-only) selects Neo vs
  classic per screen; macOS always takes classic. Verified: `xcodebuild` macOS
  Strand + iOS MOVAiOS builds green, StrandTests 2298 pass, StrandDesignTests
  147 pass, i18n audit `--ci main` clean (new literals baselined pending catalog
  extraction). Deliberate divergences and the Android parity note live in
  [NEO_DESIGN.md](NEO_DESIGN.md). Open: no on-device visual verification yet;
  Neo strings are English-source until the String Catalog absorbs them.
- 2026-12-24 — Neo follow-ups on the same branch: reverted the upstream-only
  surfaces the port reintroduced and MOVA's `8d0073fcf0` cleanup had deleted
  (SettingsAbout update checker, SettingsIPhonePage/sideload copy,
  SettingsExpiry, Diagnostics, `.movaLimitations` tile + view), and restored
  the account/hosted-sync entry points in Neo idiom — "MOVA account" row on
  Settings home + "Account & sync" on the You page (both open the shared
  `HostedSyncView`), a Neo `TodayAccountUpsell`, and the Evoveo Tech
  direction tagline as the settings footer. Onboarding's `.account` step and
  the background sync schedulers were already shared/wired. iOS build green;
  installed on iPhone 17 Pro sim + `MOVA Staging.app` on macOS for user
  testing. Caveat: Apple sign-in can't fully exercise on a simulator (no
  iCloud account); Google/email depend on `MOVA_GOOGLE_CLIENT_ID` +
  backend reachability.
- 2026-12-24 — Spec-driven workflow adopted (`specs/`, this tracker,
  `docs/DEVELOPMENT.md`, `docs/ROADMAP.md`). Spec 001 branched as
  `devin/001-polar-pmd-live-source`.
- 2026-12-24 — Spec 001 code-complete on both platforms. Design: additive PMD
  lane inside `StandardHRSource`/`StandardHrSource` (Polar straps stay
  `.liveBLE`; no new SourceKind). The start-vs-probe-vs-nothing decision lives
  in one pure, tested helper — `PolarPmdControl.sessionRequest(for:)` — on both
  platforms. Verified: PolarProtocol `swift test` 28/28, Android
  `compileFullDebugKotlin` + `testFullDebugUnitTest` (incl. 10 `PmdControlTest`
  cases), macOS `xcodebuild -scheme Strand` build. Open: hardware run on an
  OH1/Verity Sense (PPI flag polarity and the `0xF0` response layout are
  documented-but-unconfirmed per DEVICE_SUPPORT_ROADMAP §PMD).
- 2027-01-02 — Spec 001 → IN REVIEW. The code was already on `main` (merged via
  `3fd1cd3106` without a PR); audit found one AC-02 gap: the PPI→funnel gate
  (`hr > 0` publish, `blocker` drops the interval, `contact` nil) was inline in
  both `handlePpiFrame`s and unreachable by unit tests — the parity plan's
  required Kotlin pin could not exist. Extracted the gate into the pure twin
  `PolarPpiSample.hrContribution` (same pattern as `sessionRequest`), rewired
  both call sites through it, and added the identical-frame parity test on both
  platforms. Also fixed a log parity nit (Kotlin reported the post-filter count,
  Swift the frame count — both now report the decoded frame count). Verified on
  `devin/001-polar-pmd-gate`: PolarProtocol `swift test` 32/32,
  `compileFullDebugKotlin` + full `testFullDebugUnitTest`, macOS `xcodebuild
  -scheme Strand` build all green. Hardware validation still pending
  (OH1/Verity Sense).

- 2027-01-02 — Stream-liveness watchdog on `devin/2413-stream-liveness` (#2413; not a
  numbered spec — a field-incident fix). A 5/MG strap held a live link for ~5.5h with
  zero streamed data because `keepAliveFire`'s liveness fuse keyed on `lastDataAt`,
  which every `didUpdateValueFor`/`onInbound` callback fed — including solicited read
  responses (battery, DIS) and `COMMAND_RESPONSE` acks to app-sent commands — so the
  fuse could never expire. Split the clocks: `lastDataAt` stays the any-inbound
  diagnostic; new `lastStreamDataAt`/`lastStreamDataAtMs` is fed only by 0x2A37
  notifications and non-`COMMAND_RESPONSE` routed frames (type peek via
  `frameTypeName`/`Framing.typeName`, schema memoized). Silence past the existing
  family fuse (120s WHOOP4 / 600s 5-MG) bounces the link, throttled to once per
  15 min and still gated on `!backfilling`. Pure twins
  `frameFeedsStreamLiveness`/`shouldBounceForStreamSilence` in
  `Strand/BLE/StreamLiveness.swift` and the `WhoopBleClient` companion; the Android
  Connect "healthiest link" measure switched to the same clock. Verified: macOS
  `build-for-testing` green, `StrandTests/BLEManagerStreamLivenessTests` 10/10,
  Android `testFullDebugUnitTest` green (incl. `StreamLivenessTest`). Open: no
  hardware validation — the wedge needs a real strap whose notify path dies while
  the link lives.
