# 025 — Source-first onboarding and More/Settings navigation fixes

> **Status:** IMPLEMENTING
> **Branch:** `devin/025-source-first-onboarding` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

MOVA supports any band plus Apple Health (iOS) and Health Connect (Android), but the
first-run flow teaches Bluetooth and strap-wearing **before** asking where the user's
data lives, and the Connect step defaults to WHOOP. Users without a WHOOP — or who want
the native health store as their source — either pair the wrong thing or miss the health
sync entirely (it's currently a manual file import on iOS, a later Import-page action on
Android). Separately, the iOS Neo More page dropped the account entry the classic More
had, leads with a character card, and hides Settings behind an unlabeled gear; Android
More collapses the groups that hold Devices/Data Sources/Settings.

## User stories

- As a new user without a band, I can choose "Connect Apple Health" / "Connect Health
  Connect" before any Bluetooth or wear instructions, and reach Today without a strap.
- As a new user with a supported band, I am offered the native health store after
  picking my source, and I can use both.
- As a signed-out user, I can find Connections, my MOVA account, and Settings from More
  without guessing an icon.
- As a user, my character/pet selection is clearly "Change companion" and does not
  present itself as my profile or account.

## Product reference

Audit and recommendations: [`autoresearch/improve-261228-1036/mobile-ux-audit.md`](../autoresearch/improve-261228-1036/mobile-ux-audit.md).
Scope rules that constrain this spec: account stays optional; offline path unchanged;
hosted sync independent of strap sync (AGENTS.md / CLAUDE.md).

## Functional requirements

- FR-01: The onboarding source decision (band / native health store / no wearable /
  file import later) is the second step — right after Welcome — on both platforms.
  WHOOP band is the preselected default so Continue is live immediately; the picker
  is a vertical row list (icon + label + radio), not a segmented control, so all
  four sources carry equal visual weight at any text size.
- FR-02: Choosing the native health store runs the platform consent flow and a first
  read at that point in the flow (HealthKit `requestAuthorization` + `sync` on iOS;
  Health Connect permissions + `HealthConnectImporter.import` on Android), then skips
  the BandPrep/Pair/Bonded steps. Back navigation mirrors the skip.
- FR-03: Choosing a band path keeps the priming → permission → pair → bonded
  celebration order, now a single "get your band ready" page (Bluetooth explainer +
  wear/wake checklist merged); choosing "no wearable" skips straight to Profile.
- FR-03a: The wizard is 9 steps on both platforms: Welcome →
  Choose source → Account → Band prep → Pair → Bonded → Profile → Import →
  Notifications. Cut: What it does (duplicates the Welcome pitch), Expectations
  (duplicates the Terms gate attestations; its iOS-only sideload/re-sign note
  survives as a Welcome footnote), Appearance (system default; still in
  Settings), and Done (the last step's CTA is "Enter MOVA").
- FR-03b: The account step (data-residency choice: hosted sync vs fully
  local — shared `Strand/` wizard on iOS/macOS, `AccountStep` in
  `OnboardingScreen.kt` on Android) sits at position 3 —
  ahead of the band path — so a sync user signs in before the first sample lands;
  it stays optional (Continue = skip, offline boundary) and is shown for every
  source, not just bands. Both platforms offer email/password sign-in + sign-up
  and OAuth; iOS/macOS carry Apple + Google buttons, Android carries Google via
  Credential Manager (no Apple provider on Android — same asymmetry as
  `SyncAccountScreen`, which the step pares down). The server verifies Google ID
  tokens against the single `mova.oauth.google-client-id` audience, so Android's
  `MOVA_GOOGLE_CLIENT_ID` build config must match the server's configured client
  ID; with no client ID baked, the button surfaces a "not configured in this
  build" hint rather than pretending to work.
- FR-04: iOS Neo More restores the `AccountEntryCard` account entry (parity with the
  classic More), gains a Connections row to Data Sources, a labeled Settings entry,
  and the character card demoted below the sections and renamed "Your companion" /
  "Change companion".
- FR-05: Android More pins Connections (Data Sources), MOVA account & sync
  (HostedSync), and Settings rows above the collapsible groups.
- FR-06: The iOS Settings account row stops claiming "syncing" from sign-in alone;
  signed-in copy describes the destination, not a sync state.
- FR-07: Skipping onboarding's source step is always reversible later (More →
  Connections / Data Sources); account sign-in is never required.
- FR-08: A band-path user who didn't pick the health store is offered the live
  connection again on the Import step — iOS shows the Apple Health connect card
  beside the file imports (Android's Import page already carries the Health
  Connect picker). Already-authorized users see a "Connected" state only.

## Non-functional requirements

- NFR-01: No new stored values, migrations, or analytics changes — nothing
  byte-identical is touched. UI parity is feature-level per the contract.
- NFR-02: Permission prompts stay "explained first, requested on the way out" — no OS
  dialog appears before its explaining screen, and no health permission fires on step
  entry.
- NFR-03: The wizard root stays unsubscribed to live ticks (HR flicker fix is kept);
  the hidden BondWatcher pattern is preserved.
- NFR-04: HealthKit never reveals read authorization — an empty first read must
  render as "no new data", never "denied".

## Scope and out of scope

In scope: `Strand/Onboarding/OnboardingWizard.swift`, `StrandiOS/Neo/MorePage.swift`,
`StrandiOS/Neo/SettingsHome.swift` (copy only),
`android/app/src/main/java/com/mova/ui/OnboardingScreen.kt`,
`android/app/src/main/java/com/mova/ui/AppRoot.kt` (More section only), the
Android sync package (`sync/SyncOAuth.kt`, `sync/OAuthRedirectActivity.kt`,
`sync/SyncHttpClient.kt`, `sync/HostedSyncController.kt`, `sync/SyncAuthManager.kt`)
and its UI (`ui/SyncOAuthSection.kt`, `ui/SyncFormFields.kt`,
`ui/SyncAccountScreen.kt`), `app/build.gradle.kts` + `AndroidManifest.xml` for the
Google client-ID/redirect wiring, strings.xml locales as needed.

Out of scope: a unified "Connections hub" screen merging Data Sources + Devices;
moving the character picker into Settings → Look; changing what Health Connect/HealthKit read or
write; any sync-scheduler behaviour.

## UI wireframe

```text
Onboarding (both platforms):
  Welcome → What it does → Expectations → Choose your source
        ├─ Band (WHOOP / other wearable) → Bluetooth → Wear → Pair → (Bonded) → …
        ├─ Apple Health / Health Connect → OS consent → first read → Profile → …
        └─ No wearable → Profile → …
  → Import → Notifications → Appearance → (Account, iOS) → Done

iOS Neo More:          Android More:
  More        [Settings] More (header)
  [Account & sync card]  [Connections · MOVA account · Settings pinned card]
  [Connections row →]    Insights ▾ Body ▾ Data ▸ App ▸
  Body ▸ Insights ▸ …
  [Your companion card]  (Settings lives in the pinned card, not only App ▸)
```

## Existing reusable components

- `AccountEntryCard(repo:)` (`Strand/Screens/AccountEntryCard.swift`) — the classic
  More's account card; reuse verbatim in Neo More.
- `HealthKitBridge` (`StrandiOS/Health/HealthKitBridge.swift`) — `requestAuthorization`,
  `sync`, `AuthState`; iOS-only, must be `#if os(iOS)`-gated in the shared wizard.
- `HealthConnectImporter` (`android/…/ingest/HealthConnectImporter.kt`) — `sdkStatus`,
  `selectedCategories`, `permissionsFor`, `hasUnaskedPermissions`,
  `markPermissionsAsked`, `import`; the Connect step reuses these, not a rewrite.
- `Destination.DataSources / .HostedSync / .Settings` + `MoreRow` (Android) — pinned
  More rows reuse existing destinations and strings.
- `MoreDestination.dataSources` (iOS) — the Connections row pushes this existing route.

## Affected source files

- `Strand/Onboarding/OnboardingWizard.swift` — step reorder + source step + iOS-only
  Apple Health source.
- `StrandiOS/Neo/MorePage.swift` — account card, Connections row, Settings tile,
  companion demotion/rename.
- `StrandiOS/Neo/SettingsHome.swift` — signed-in account row copy.
- `android/app/src/main/java/com/mova/ui/OnboardingScreen.kt` — page reorder, source
  split, Health Connect source option, skip logic, `Account` page + `AccountStep`.
- `android/app/src/main/java/com/mova/ui/AppRoot.kt` — pinned More rows.
- `android/app/src/main/java/com/mova/sync/SyncOAuth.kt` +
  `OAuthRedirectActivity.kt` — Google code flow (PKCE + Custom Tab, twin of the
  iOS `GoogleSignInCoordinator`).
- `android/app/src/main/java/com/mova/sync/SyncHttpClient.kt` +
  `HostedSyncController.kt` — `oauth()` POST `/api/v1/auth/oauth` +
  `signInWithOAuth` (twins of iOS `SyncHTTP.oauth` / `HostedSyncStore`).
- `android/app/src/main/java/com/mova/sync/SyncAuthManager.kt` — baked
  `MOVA_DEFAULT_SYNC_URL` BuildConfig field wins over the stored URL (twin of the
  iOS `MovaDefaultSyncServerURL` Info.plist bake).
- `android/app/src/main/java/com/mova/ui/SyncOAuthSection.kt` +
  `ui/SyncFormFields.kt` + `ui/SyncAccountScreen.kt` — shared Google sign-in card
  + shared field/attest composables; the account screen gains the OAuth card and
  a read-only server row when the URL is baked.
- `android/app/build.gradle.kts` + `AndroidManifest.xml` — Credential Manager /
  `androidx.browser` deps, `MOVA_GOOGLE_CLIENT_ID`/`MOVA_DEFAULT_SYNC_URL` config
  fields, `oauth2redirect` manifest placeholder + redirect activity.
- `android/app/src/test/java/com/mova/sync/SyncOAuthTest.kt` — JVM tests for the
  auth-URL contract, PKCE S256, JWT claims decode, and the `oauth()` payload.
- `android/app/src/main/res/values*/strings.xml` — onboarding account + OAuth card
  keys in all shipped locales.

## Dependencies on other features

HealthKit entitlement builds only for the iOS native-health option (`#if os(iOS)` +
entitlement guard; entitlement-missing builds keep the file-import path).

## Cross-platform parity plan

Nothing stored or computed changes — no byte-identical twin is needed. Feature parity
requirement: both platforms offer (a) a source-first choice, (b) native health-store
consent + first read in-flow, (c) identical skip semantics, (d) pinned account +
connections entries, (e) the same 9-step order including the account step at
position 3. The Android account step posts to the same endpoints as iOS
(`/api/v1/auth/login`, `/api/v1/auth/register`, `/api/v1/auth/oauth`); the
remaining asymmetry is provider coverage (no Apple button on Android), matching
the standing `SyncAccountScreen` capability set.

## Measurable acceptance criteria

- AC-01: Fresh install: the flow is 9 steps on both platforms; the source
  picker is the step immediately after Welcome, and the account step follows
  it ahead of the band path on both; no Bluetooth copy or prompt precedes
  either.
- AC-02: Android: choosing Health Connect triggers the HC permission flow and a first
  `HealthConnectImporter.import`; BandPrep/Pair/Bonded are skipped forward and back.
- AC-03: iOS: choosing Apple Health triggers `requestAuthorization` + `sync`;
  BandPrep/Pair/Bonded are skipped forward and back. Build compiles for macOS
  (option hidden there) and iOS.
- AC-04: Both platforms: band choice preserves the merged BandPrep → pair → bonded
  flow, requesting Bluetooth only when leaving BandPrep (Android) / on first scan
  (iOS lazy request); "no wearable" jumps to Profile.
- AC-05: iOS Neo More shows the account card and a Connections row above the tile
  sections; Settings is reachable as labeled text; the character card reads "Your
  companion" / "Change companion" and sits below the sections.
- AC-06: Android More shows Connections, MOVA account & sync, and Settings without
  expanding any group.
- AC-07: The signed-in iOS account row no longer asserts active sync.
- AC-08: `xcodebuild` (MOVAiOS + Strand) and `compileFullDebugKotlin` +
  `testFullDebugUnitTest` are green.

## Automated testing requirements

- `cd android && ./gradlew compileFullDebugKotlin testFullDebugUnitTest`
- `xcodegen generate && xcodebuild -project Strand.xcodeproj -scheme MOVAiOS
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`
- `xcodebuild -project Strand.xcodeproj -scheme Strand -destination 'platform=macOS'
  CODE_SIGNING_ALLOWED=NO build` (shared wizard must still compile for macOS)
- `Tools/i18n_audit.py --ci` if new literals land.

## Manual validation requirements

Not yet performed — BLE pairing and HealthKit consent need physical devices/emulators:
record iOS device + Android device/emulator walkthroughs of AC-01..AC-04 here when done.
Health-only, band-only, both, and neither paths; partial HC grants; entitlement-missing
iOS build.

## Definition of Done

- All FR/AC items implemented; skips correct in both navigation directions.
- `compileFullDebugKotlin` green; `xcodebuild` iOS + macOS builds green.
- PROGRESS.md updated with status + evidence; this spec committed on the branch.
- Honest status reported: COMPILED is not VERIFIED — device walkthrough recorded or
  explicitly flagged as pending.
