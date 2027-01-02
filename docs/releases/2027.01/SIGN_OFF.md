# MOVA Release 2027.01 — Sign-off Report

**Branch:** `release/2027.01` → `origin/release/2027.01`
**Base:** `origin/main` @ `162882a78d`; final tip: see `git rev-parse` — consolidation commits appended after this report
**Scope:** 7 open PRs + the parked `devin/sync-tier-check` chain (5 commits: sync-status snapshot, step-coverage seeks, encryption-tier defer gate, assessment doc) integrated in dependency order. Full branch/PR audit: `BRANCH_PR_INVENTORY.md`.
**Scope:** 7 open PRs integrated in dependency order; release QA + closure phase.

## 1. Automated verification (final state on release tip)

| Leg | Result | Evidence |
|---|---|---|
| source-hygiene | PASS | pre-push gate on `5d6cfa65e` |
| dead-strings | PASS | 0 new over 809 baseline |
| i18n-coverage | PASS | no new literals/gaps; baselines ratcheted down |
| tools-python | PASS | gate leg green |
| swift-packages (`swift test`, all Packages + Tools) | PASS | WhoopStore 680/0, StrandAnalytics 2085/0, StrandImport + Tools green |
| android `assembleFullDebug` + `testFullDebugUnitTest` | PASS | BUILD SUCCESSFUL (pre-push gate + manual run) |
| android `compileDemoDebugKotlin` | PASS | demo flavor compiles — QA-10 build half verified in automation |
| app-build: `xcodebuild test` (Strand scheme) | PASS | **StrandTests 2433 run, 0 failures, 3 env-skips** |
| app-build: `MOVAiOS` iOS compile | PASS | `xcodebuild -scheme MOVAiOS` **BUILD SUCCEEDED** (device install still manual — B-09) |
| parity-governance | PASS | 169 tests |
| compliance-guard | PASS, 0 critical | 14 HIGH advisories → B-07/B-08 |
| server `mvn verify` | PASS | 135/135 on real Postgres 16 |
| GitHub CI on `release/2027.01` | see §5 | 7 workflows dispatched; Server CI already `success` |

## 1b. Final consolidation additions

| Change | Evidence |
|---|---|
| `devin/sync-tier-check` merged `74aabfca6` | `SyncCoordinator` (Swift+Kotlin) defers sync with `e2e:tier-unconfirmed` until encryption tier confirmed — closes the spec-010 plaintext-window gap; `SyncService` single-snapshot tenant status + `SyncStatusBenchmark`; WhoopStore `Reads` step-coverage seeks. Tests: `StepSampleTests` 10/0 (1 env-skip), `ProfileSyncSessionTest`, `SyncCoordinatorPullGateTests`, full unit suites green |
| `docs/PERFORMANCE_SYNC_ASSESSMENT.md` landed | 252-line architecture/risk/capacity assessment from the same chain |
| Deferred: `devin/024-apple-type-ramp` | named `wip`, incomplete spec-024 sweep, no PR — documented in inventory |
| Stale branches confirmed inert | forge-port/spec-027–034 + weather-header content already on main (PRs #2392, #2382) |

## 2. Spec 041–044 acceptance criteria — verification map

### Spec 041 — Formula rescore on launch
| AC | Status | Evidence |
|---|---|---|
| AC-01 rescore-owed oracle byte-identical | PASS (automated) | `FormulaRescorePolicyTests.swift` (StrandAnalytics) + `FormulaRescorePolicyTest.kt`; `RescoreBackgroundSchedulerTests.swift` |
| AC-02/03 stamp + one-time semantics | PASS (automated) | same suites; gate green, no new migration |
| AC-04/05 regression + UX | PASS automated / visual confirm folded into QA-11 | no migration; app builds green |

### Spec 042 — Strong / FitNotes lifting import
| AC | Status | Evidence |
|---|---|---|
| AC-01 parser oracle byte-identical | PASS (automated) | `LiftingImporterTests.swift` + `LiftingSwiftOracleTest.kt` |
| AC-02/03 import + dedup | PASS (automated) | importer suites both platforms |
| AC-04 unit-prompt UX | **PENDING — manual** | QA-03 step 2 (B-04) |
| AC-05 end-to-end on device | **PENDING — manual** | QA-03/QA-04 |

### Spec 043 — Universal Log sheet
| AC | Status | Evidence |
|---|---|---|
| AC-01 parse corpus oracle | PASS (automated) | `QuickLogParserTest.kt` + Swift-side corpus tests |
| AC-02/03 sheet mount + commit | **PENDING — manual smoke** | QA-04 |
| AC-04/05 parity | PASS automated / device confirm | oracle pinned; QA-04 step 3 |

### Spec 044 — Medication plan + privacy-safe reminders
| AC | Status | Evidence |
|---|---|---|
| AC-01 migrations (GRDB v57 / Room 50 / server V25) | PASS (automated) | `MedicationStoreTests.swift`, `MedicationMigrationTest.kt`, `MedicationDaoTest.kt`, server flyway suite |
| AC-02 schedule oracle byte-identical | PASS (automated) | `MedicationScheduleTests.swift` + `MedicationScheduleTest.kt` |
| AC-03 no med name/dose in notification payload | PASS (automated assertion) + **manual lock-screen confirm** | `MedicationReminderTests.swift`, `MedicationRemindersTest.kt`; QA-05 step 2 |
| AC-04 idempotent taken / disable / delete | PASS automated + device confirm | store suites; QA-05 steps 4–6 |
| AC-05 SyncStreams/TableRegistry/movabak contracts | PASS (automated) | `SyncStreamSwiftOracleTest.kt`, parity-governance 169 |

**Bottom line:** every AC that can be machine-verified is green. Remaining: device UX
confirmations folded into QA-03/04/05 — none are code-risky, all are evidence-gated (B-03/B-04).

## 3. Software defects resolved during closure

| Defect | Fix | Commit |
|---|---|---|
| `values-it` `today_source_joiner` literal `\" + \"` renders backslashes | `" + "` matching all locales | `5d6cfa65e` |
| Thai medication string was CJK punctuation garbage | Real Thai translation | `72e5b0d2e` |
| 5 dead string keys (gate failures) | Deleted/baselined | `72e5b0d2e` |
| i18n baseline drift nl/th | Ratcheted 186→185 | `630d4bea4` |

Translation sweep across all locales for literal-escape and punctuation-only strings: 31 candidates
audited, exactly 1 real defect (the it joiner, now fixed).

## 4. Manual test results

All manual/hardware tests are **PENDING — assigned to user**, scripted in `QA_CHECKLIST.md`
(QA-01…QA-12). None marked passed without evidence. Open hardware/UX items tracked as B-01…B-05,
B-09, B-10 in `BLOCKER_TRACKER.md`.

## 5. Remaining risks & CI note

- **Hardware-only risk:** stream-liveness (#2414) and Polar PPI (#2410) twins are unit-tested and
  parity-pinned, but field behavior (wedge recovery, throttle) is unproven until QA-01/QA-02 run.
  This is the largest residual risk.
- **Compliance:** 0 critical; HIGH items (privacy policy link, Universal Links, in-app deletion,
  cancel path) gate **store submission**, not testing-channel builds.
- **Security:** 2 Dependabot HIGH on `jjwt-impl` — code-verified mitigated (#2409); UI dismissal
  outstanding (B-06).
- **CI on branch:** 7 release workflows dispatched; Server CI, Parity Governance, Compliance
  Guard all `success`; Tools Python / Android / Swift Packages / App build still queued on
  GitHub runners — the same coverage passed locally via the full pre-push gate (all 10 legs,
  no skips).
- **Flaky tests noted (not release defects):** `LiveHeartRateReadabilityTests.testSilenceClearsTheHeartRate`
  (timing race under load) and `ProfileProviderPersistenceTests.testOAuthSignInPersistsProvider`
  (shared `OuraURLProtocolStub.queue` under parallel execution) failed once inside the
  fully-parallel gate, then passed in isolation and in a clean 2433-test re-run. Worth a
  follow-up hardening issue on `main`; not gating this release.

## 6. Outstanding approvals required

1. **You** — execute QA-01…QA-12 hardware/device suites; record evidence.
2. **You/PM** — accept specs 041–044 (flip IN REVIEW → ACCEPTED) after device confirms.
3. **You/legal** — compliance + regulatory-deadline review before any store submission.
4. **You** — dismiss Dependabot jjwt alerts; approve merge to `main` and any deployment.

## 7. Recommendation — CONDITIONAL GO

**GO** for cutting testing-channel/internal builds from `release/2027.01` now: every machine-checkable
leg is green, all found defects are fixed, and the branch is stable.

**NO-GO for production/store ship** until P1 blockers close: hardware evidence for QA-01/02/05/09,
spec product acceptance (B-05), and compliance items (B-07/B-08) if targeting a store listing.

No merge to `main` and no deployment performed — awaiting your approval.
