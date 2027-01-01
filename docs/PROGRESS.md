# PROGRESS.md — spec implementation tracker

One row per spec; append a dated entry to the log when status, evidence, or next
action changes. Status vocabulary: DRAFT / IMPLEMENTING / IN REVIEW / ACCEPTED /
BLOCKED (see [`DEVELOPMENT.md`](DEVELOPMENT.md) §"Status honesty").

| Spec | Branch | Status | Automated checks | Manual / hardware validation | Reviewer | Next action |
|------|--------|--------|------------------|------------------------------|----------|-------------|
| [001 Polar PMD live source](../specs/001-polar-pmd-live-source.md) | `devin/001-polar-pmd-live-source` | IMPLEMENTING | `swift test` PolarProtocol 28/28; `compileFullDebugKotlin` + `testFullDebugUnitTest` green; xcodebuild macOS app build green | — pending (needs OH1/Verity strap; PPI flag polarity + 0xF0 layout unconfirmed) | — | Commit + PR; hardware validation on a PPI-capable Polar |
| [002 Fitbit / Google Health import](../specs/002-fitbit-google-health-import.md) | — | DRAFT | — | — | — | Spec review; Fitbit Web API sunsets Sept 2026 — confirm Google Health API surface |
| [003 Garmin deep data](../specs/003-garmin-deep-data.md) | — | DRAFT | — | — | — | Spec review |
| [004 Amazfit / Zepp deep streams](../specs/004-amazfit-zepp-deep-streams.md) | — | DRAFT | — | — | — | Spec review; key-paste UX precedent exists in Huami lane |
| [005 Xiaomi live BLE](../specs/005-xiaomi-live-ble-sync.md) | — | DRAFT | — | — | — | Spec review; protobuf-v2 re-derive is the big lift |
| [006 Oura BLE shipping](../specs/006-oura-ble-shipping.md) | — | DRAFT | — | — | — | Spec review; inventory remaining drain/activity gaps vs OURA_PROTOCOL.md |
| [007 Profile prefill](../specs/007-profile-prefill.md) | — | DRAFT | — | — | — | Spec review; depends on unified-profile follow-through |
| [008 Avatar sync](../specs/008-avatar-sync.md) | — | DRAFT | — | — | — | Spec review; server migration + upload path design |
| [009 Per-strap calibration sync](../specs/009-per-strap-calibration-sync.md) | — | DRAFT | — | — | — | Spec review; blocked on strap-identity design |
| [010 E2E encryption](../specs/010-e2e-encryption.md) | — | DRAFT | — | — | — | Spec review; key-management UX is the open question |
| [021 Today visual parity](../specs/021-today-visual-parity.md) | `devin/021-today-visual-parity` | IMPLEMENTING | `Tools/check.sh --quick` green; `assembleFullDebug` + `testFullDebugUnitTest` green; `xcodebuild` MOVAiOS + Strand builds green; targeted StrandTests pass; widget rings shrink-to-column | Not exercised on device (UI states verified at source level only) | Pending | Device walkthrough of AC-01..AC-08 both designs; commit + PR |
| [022 Profile continuity](../specs/022-profile-continuity.md) | `devin/022-profile-continuity` | IMPLEMENTING | `Tools/check.sh` all gates green: server 104 tests incl. PUT row-lock concurrency (RED-proven), Android `testFullDebugUnitTest` green incl. `ProfileSyncSessionTest` + `ProfileStoreAgeMigrationTest`, app-build incl. StrandTests 2304 (`ProfileStoreDobMigrationTests` 6/6), WhoopStore `BackupSettingsTests` 14/14 | Upgrade/reinstall DOB preservation not exercised on device; FR-02 pending-ack UX + FR-03 account scoping not yet implemented | Pending | Commit civil-DOB slice; remaining phases (pending marker UI, sign-out scoping, release gate) per spec |
| [023 Quiet workout detection and 24-hour review](../specs/023-auto-detect-confirm-relabel.md) | `devin/023-auto-detect-relabel` | IMPLEMENTING | `Tools/check.sh` all gates green: parity ratchet 0 errors (incl. `out_of_scope_twin` disposition for `mergeStepByTs`), tools-python 328 tests, i18n diff gate, Android `compileFullDebugKotlin` + `testFullDebugUnitTest`, macOS `xcodebuild` + StrandTests (`DetectedWorkoutReconciliationTests` 6/6), StrandDesign `swift test` 147 | Not exercised on device; Auto classifier accuracy unvalidated on hardware (per-sport gate per spec) | Pending | Commit; device walkthrough of review shelf/Auto consent; per-sport validation before enabling classifier profiles |
| [024 Apple-standard type ramp](../specs/024-apple-type-standard.md) | `devin/024-apple-type-ramp` | IMPLEMENTING | `Tools/check.sh --quick` all gates green; StrandDesign `swift test` 147/147; `xcodebuild` Strand (macOS) + MOVAiOS (iOS sim) builds green; Android `compileFullDebugKotlin` green | Not exercised on device; body 15→17 may overflow fixed-height tiles on dense Neo pages — needs a device walkthrough | Pending | Commit + PR; on-device visual check vs Apple Fitness Summary |


## Log

- 2026-12-27 — Spec 024 implemented on `devin/024-apple-type-ramp`: Apple
  Health/Fitness type standard adopted. Weights retuned to Apple — semibold card
  titles (`NeoStyle.cardTitle`), bold-not-heavy numerals (`NeoStyle.*Number`,
  `NeoKit.*Number`, all view `.heavy` uses), `.title2`-bold section headers;
  `NeoStyle.body`/`bodyStrong`/`button` moved from `.subheadline`(15) to
  `.body`(17). `StrandFont` stale size comments corrected (body=17, subhead=15,
  footnote=13) — the drift had made Android `MovaType` hardcode 15/13/11; twin
  now mirrors the real ramp (17/15/13 + bodyNumber 17). New
  `StrandFont.style(_:weight:)` named-style helper; ~280 ad-hoc
  `.font(.system(size:))` call sites across `StrandiOS`+`Strand` routed onto the
  ramp (numerals ≥35 → `StrandFont.number` with tabular digits; 11–34 → named
  styles). Exempt: Canvas/chart internals, SF-symbol sizing, 9–10 pt micro
  labels, one runtime-conditional size. Verified: StrandDesign swift test
  147/147, xcodebuild Strand + MOVAiOS green, compileFullDebugKotlin green,
  `Tools/check.sh --quick` green. Open: no on-device visual check; dense-tile
  overflow risk from the 15→17 body bump unverified.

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
