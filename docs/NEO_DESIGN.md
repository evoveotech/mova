# Neo design (iPhone) — the `NeoDesign` runtime gate

Ported from the upstream noop iPhone redesign (ryanbr/noop#3005). Upstream rewrote
the iOS half of every shared screen in place behind `#if os(iOS)`; MOVA keeps **both**
layouts compiled and lets the wearer pick at runtime.

## The toggle

- Setting: **Settings → Appearance → App design** (present in both the classic
  `appearanceCard` and Neo's `SettingsLookPage`).
- Storage: `UserDefaults` key `mova.neoDesign` (`NeoDesign.storageKey`), Bool,
  **default ON** — a fresh install (`object(forKey:) == nil`) reads as the new design.
- Gate: `NeoDesign.enabled` (StrandDesign). Returns `false` on macOS always; on iOS it
  reads the key live so non-View helpers (palette/metrics) see the current value. Views
  that must re-render on a flip read the same key through `@AppStorage`.

## The pattern

```swift
@ViewBuilder private var page: some View {
    #if os(iOS)
    if NeoDesign.enabled { neoPage } else { classicPage }
    #else
    classicPage
    #endif
}
```

- `neo*` declarations reference `StrandiOS/Neo` types, so they stay inside
  `#if os(iOS)` blocks.
- `classic*` declarations are **ungated** — they are both the iOS fallback and the
  macOS path.
- Component-level dual looks inside `Packages/StrandDesign` use plain runtime
  `NeoDesign.enabled` checks (no `#if`), because `NeoStyle`/`NeoHue`/`NeoType`
  compile cross-platform and the flag is always `false` on macOS.

## What shipped in the port

- `StrandiOS/Neo/` — the full iPhone page set (Today plan/tiles, Health, Sleep,
  Coach, Settings, Devices, Breathe, Lab Book, Lift, Insights, customisation).
- `Packages/StrandDesign`: `CharacterArt`, `CharacterPose`, `CharacterView`
  (StrandiOS), `NeoKit`, `NeoStyle`, `NeoHue`, `NeoDesign`; gated redesign variants
  inside Palette/Typography/Components/charts/buttons/cards.
- `Strand/AI`: Apple Intelligence coach provider (`AppleIntelligence`,
  `AppleCoachPolicy`, `CoachCopy`, `CoachPermission`) wired into `AICoach`/
  `AIProvider` behind `CoachModelChoice`. The Private Cloud Compute code paths are
  `#if compiler(>=6.4)`-gated: they name iOS 27 SDK symbols
  (`PrivateCloudComputeLanguageModel`, `LanguageModelError`,
  `SystemLanguageModel.Error`, `LanguageModelSession.Error`) that do not exist in
  the Xcode 26.x toolchain, so on current toolchains private servers report
  unavailable — the same end state as lacking the managed PCC entitlement.
- Root shell: `RootTabView` keeps the classic tab shape; Neo pages are reached via
  navigation + `MorePage` when the toggle is on.

## Deliberate divergences from upstream

- **No Test Centre.** MOVA deleted that subsystem; Neo's log card routes to iPhone
  settings instead, and the TestCentre pages were not ported.
- **No Oura/experimental device types.** `AddDeviceWizard.DeviceType` only carries
  whoop5mg / whoop4 / hrStrap / gymEquipment; unlisted brands surface inside the
  strap scan, not as wizard rows.
- **`limitedLive`, `liveSessionsEnabled`, `sleepStagerV2Key`**: MOVA's names for
  upstream's `experimentalLive` / `liveSessionsBeta` / `experimentalSleepV2Key`.
- **`CoachModelChoice`** model selection (`selectModel`) replaces upstream's
  string `model`/`setCustomModel` API.
- **Account & hosted sync.** Upstream has no accounts, so the port added the
  MOVA-only surfaces back in Neo idiom: a state-aware "MOVA account" row on
  Settings home (`SettingsAccountBlock`) and an "Account & sync" entry on the
  You page, both presenting the shared `HostedSyncView` sheet (Apple/Google
  OAuth + email/password + sync controls); plus a Neo `TodayAccountUpsell` in
  `todaySections` matching the classic `AccountUpsellCard` mounts. The shared
  onboarding `.account` step, `HostedSyncScheduler`, and
  `HostedSyncBackgroundScheduler` were already wired on iOS.
- **Product-direction footer.** Settings home ends with the Evoveo Tech
  tagline ("local-first … sign in for cloud sync … or run fully offline"),
  the Neo counterpart of the classic settings "Built by" tail.

## Android parity note

The Neo design is **iOS-only by construction** — every Neo page and every
`NeoDesign.enabled` gate compiles to the classic path on macOS, and Android was
never in upstream's scope. The Android redesign already shipped independently
(noop#3003 port, PR #2369: Today/Trends/Goals/Health + workout tracker,
Data-Focused Modern / Electric Precision per DESIGN_SYSTEM.md). If the Neo
character-led direction should also reach Android, that is a **separate Compose
effort**: the shared contract to keep is behaviour-level only (settings toggle,
default-on for new installs, classic fallback), never pixel parity — the palettes,
characters and charts are platform-native by design. A matching toggle key and
copy audit would be needed on the Kotlin side before any work starts.

## Localization status

Neo copy ships **English-source only** for now: the ~1,300 new `Text`/
`String(localized:)` literals are recorded in `Tools/i18n_audit_baseline.json`
(the audit's ratchet backlog) because `xcodebuild` does not merge extracted
strings into `Localizable.xcstrings` — extraction happens on Xcode.app builds.
When the catalog next absorbs them, the focus-locale (de/es/fr/pt-PT) gap counts
will need attention, either as translations or via the ratchet allowance.
