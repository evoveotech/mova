# MOVA 2027.01 — Release-Blocker Tracker

Single source of truth for everything standing between `release/2027.01` and ship.
Status: OPEN / IN PROGRESS / CLOSED. Priority: P0 = cannot ship, P1 = must close before production
ship (testing-channel builds may proceed), P2 = fix or consciously accept.

## Open blockers

| ID | Item | Owner | P | Status | Resolution path |
|---|---|---|---|---|---|
| B-01 | Polar PPI hardware validation (QA-01) — spec 001 AC requires real OH1/Verity Sense run | User | P1 | OPEN | Run QA-01; attach PPI export + logs |
| B-02 | Stream-liveness wedge validation WHOOP 4.0/5-MG (QA-02) — #2414 field fix unverified on hardware | User | P1 | OPEN | Run QA-02; attach wedge→recovery evidence |
| B-03 | Medication reminder fire→tap→mark-taken on device incl. payload privacy (QA-05) | User | P1 | OPEN | Run QA-05; lock-screen screenshot proves no med name |
| B-04 | Strong CSV unit-prompt walkthrough (QA-03 step 2) | User | P2 | OPEN | QA-03 step 2 evidence |
| B-05 | Spec 041–044 product acceptance — specs still IN REVIEW | User/PM | P1 | OPEN | Review ACs vs sign-off §Spec verification; flip status to ACCEPTED in specs + PROGRESS.md |
| B-06 | Dependabot HIGH: `jjwt-impl` JWE DoS ×2 | User | P2 | OPEN | #2409 verified code-level mitigation; dismiss alerts in GitHub Dependabot UI (no code change needed) |
| B-07 | Compliance HIGH backlog — privacy policy link (APPLE-5.1.1), Universal Links vs custom scheme, in-app account deletion, subscription cancel path, org-registration signal | User/legal | P1 for store submission | OPEN | Store-submit gate only; does not block testing builds. See compliance-guard report |
| B-08 | Regulatory deadlines (compliance-guard dated items) | User/legal | P1 | OPEN | Review `data/regulatory-deadlines.json` items due before ship date |
| B-09 | iOS device smoke: MOVAiOS installed + basic launch/BLE on real iPhone | User | P1 | OPEN | Build succeeded in automation; install + launch is remaining step |
| B-10 | E2EE two-device + cross-platform restore walkthrough (QA-06/07/08) | User | P1 | OPEN | QA-06–08 evidence |
| B-11 | Release-branch CI confirmation (7 workflows dispatched on release/2027.01) | Devin/CI | P2 | IN PROGRESS | Await run results; Server CI already green |

## Closed during final consolidation

| ID | Item | Resolution |
|---|---|---|
| C-07 | `devin/sync-tier-check` chain unintegrated (sync status snapshot, step-coverage seeks, encryption-tier defer gate, assessment doc) | Merged `74aabfca6`; 4 sibling branches confirmed contained/patch-identical |
| C-08 | Branch/PR audit — 16 unmerged remote branches unaccounted | `BRANCH_PR_INVENTORY.md`: 10 already-on-main stale, 5 consolidated, 1 deferred (`devin/024-apple-type-ramp`, named wip) |

## Closed during release integration

| ID | Item | Resolution |
|---|---|---|
| C-01 | dead_string_lint failures (3 stale xcstrings keys, 2 dead Android keys) | Fixed in `72e5b0d2e`; leg re-run green |
| C-02 | Corrupted Thai translation (CJK punctuation placeholder) | Real Thai string in `72e5b0d2e` |
| C-03 | i18n extra-locale baseline drift (nl/th) | Ratcheted 186→185 in `630d4bea4` |
| C-04 | `values-it` `today_source_joiner` literal `\" + \"` (would render backslashes) | Fixed to `" + "` matching all other locales |
| C-05 | `app-build` leg env block (TCC consent hang on gate run) | Environmental; `xcodebuild test` ran standalone: 2433 tests, 0 failures |
| C-06 | Android leg skipped by gate (gitignored `local.properties`) | Restored in worktree; `assembleFullDebug` + `testFullDebugUnitTest` green; `compileDemoDebugKotlin` also green |

## Not blockers — consciously deferred

- 14 compliance-guard HIGH advisories beyond B-07 items (advisory only, 0 critical).
- Swift-6 actor-isolation warnings in app targets (warnings, not errors; tracked separately).
- Room KSP warning: `LiftEntities.kt:318` `programId` FK without index — perf nit, not a gate.
