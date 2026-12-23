# MOVA UI Dynamism & Design-System Audit

**Date:** 2026-12-23 · **Branch:** `docs/design-dynamism-audit` · **Base:** `main` @ `95b002d9b`
**Scope:** every user-facing surface — iOS app (MOVAiOS), macOS app (Strand, reference implementation),
iOS widgets + Live Activities, watchOS app + complications, Android app (Full/Demo), Android Glance widgets.
**Method:** static source audit — token-vs-literal grep counts, per-screen source inspection, manifest/plist/
resource analysis. This is **code-level evidence, not runtime verification**: no claim below is based on
rendered output on a device; anything visual marked "should/may" needs an on-device pass to confirm.

---

## 1. Executive summary

**Is MOVA's UI dynamic? Mostly yes — and in the two hardest dimensions, it is exemplary.**

"Dynamic" is decomposed below into eight adaptivity dimensions (§2). On the two that enterprise
design systems most often get wrong — **color theming** and **localization** — MOVA is ahead of most
production apps: a single-token, dual-hex dynamic-color architecture on Apple platforms and a
snapshot-swapped twin on Android, plus a CI-gated, 12-locale localization pipeline. On the
**layout-adaptivity** dimensions — multi-size layouts, text-scale-driven reflow, widget size classes,
tablet/foldable handling — MOVA is a deliberately **fixed-rhythm, phone-first design**: it adapts at
the *token* level everywhere, but at the *geometry* level only in a handful of places.

TL;DR verdict per surface:

| Surface | Verdict | One-line summary |
|---|---|---|
| macOS app (`Strand`, ref impl) | **Substantially dynamic** | Token-driven, dark/light, 12 locales, deep a11y, resizable window; fixed-pt numerals + fixed card heights are the residue |
| iOS app (MOVAiOS) | **Substantially dynamic** | Same shared screens + Dynamic Type capped at `.accessibility1`; portrait-locked on iPhone; iPad gets a 700pt centered column, not a multi-pane layout |
| iOS widgets + Live Activities | **Partially dynamic** | Family-adaptive + rendering-mode-aware, palette-token colors; fixed-pt fonts, English-only (documented limitation) |
| watchOS app + complications | **Partially dynamic** | Dark-only by design; 3 of 4 pages GeometryReader-adaptive; glance ring fixed at 52pt across case sizes; complications adapt per family and are localized |
| Android app | **Substantially dynamic** | Same token architecture in Compose (Palette/MovaType/Metrics), true light+dark, 10-locale in-app override; **zero window-size-class handling** — no tablet/foldable/landscape layouts; touch targets under the 48dp guideline in places |
| Android widgets | **Partially dynamic** | Theme-aware + language-following; only HR/Stress read `LocalSize` (and only for the chart bitmap); no `SizeMode.Responsive`; fixed-sp text |

The gap summary in one sentence: **MOVA's *styling* is dynamic and its *geometry* is fixed** — which
is a legitimate product aesthetic (WHOOP and Oura are also portrait-locked, single-column apps), but
it leaves real, itemized debt in §9 on accessibility text scaling, tablet/foldable layouts, keyboard
insets on Android, and widget localization.

---

## 2. What "dynamic" means — the audit dimensions

| # | Dimension | Enterprise-grade means | Primary benchmark |
|---|---|---|---|
| D1 | **Design tokens vs literals** | Colors/spacing/type resolve through a token layer, not raw values at call sites | Material 3 token model, Apple semantic colors |
| D2 | **Dark/light adaptivity** | Both schemes, system-follow + in-app override, no scheme-invariant chrome | Apple `UIColor` dynamic providers, M3 `colorScheme`, Material You |
| D3 | **Text scaling** | System font size scales text AND layout reflows to keep it readable | Apple Dynamic Type, Android `fontScale`, WCAG 1.4.4 (200% resize) |
| D4 | **Layout adaptivity** | Layout changes at window/size breakpoints — multi-pane, rail-vs-bar, content caps | Apple size classes, M3 window breakpoints (compact/medium/expanded) |
| D5 | **Orientation & window** | Rotation and free-form windows handled, or lock is deliberate and justified | HIG layout guidance; Android 16 ignores orientation locks ≥600dp |
| D6 | **Localization & RTL** | All user strings localized, locale switching works, RTL-safe | i18n coverage, `locales_config.xml`, `supportsRtl` |
| D7 | **Accessibility** | Labels, touch targets ≥44pt/48dp, contrast, reduce-motion, not color-alone | WCAG 2.2 AA, Apple 44×44pt, Material 48×48dp |
| D8 | **Insets & edge-to-edge** | Safe areas/system bars/IME respected, measured not assumed | `safeAreaInset`, `WindowInsets`, `imePadding` |
| D9 | **Widget adaptivity** | Widgets respond to offered size/family, wallpaper, lock-screen mode | WidgetKit families + `widgetRenderingMode`, Glance `SizeMode.Responsive` + `glanceThemeAware` |

Ratings vocabulary used throughout: **Dynamic** (adapts correctly at runtime), **Partially**
(mechanism exists, incomplete coverage), **Static** (hardcoded / does not adapt).

---

## 3. The design-system architecture (what already exists)

Both platforms implement the *same* "Titanium & Gold" token system, byte-mirrored by contract — this
is the strongest part of the codebase and the reason most screens inherit dynamism for free.

### Apple: `Packages/StrandDesign` (~11k LOC)

| Layer | Implementation | Evidence |
|---|---|---|
| Color tokens | `StrandPalette` — semantic surfaces, text ramps, domain color worlds, data ramps; every token is `Color(light:dark:)` → a **UIColor/NSColor dynamic provider** that re-resolves on scheme flip with zero call-site plumbing; watchOS resolves to dark | `Palette.swift:33–71, 51–55` |
| Type scale | `StrandFont` — `title1/title2/headline/body/subhead/caption/footnote/overline` built on `Font.system(.textStyle)` → **scale with Dynamic Type**; `display/rounded/number/mono(size)` → **fixed-point**; `overlineScaled` uses `UIFontMetrics` (the lone scaled-custom escape) | `Typography.swift:15–91` |
| Spacing/metrics | `MovaMetrics` — `space1…space10` ramp + fixed heights (`tileHeight=96`, `keyMetricTileHeight=122`, `chartHeight=220`, `controlHeight=48`) | `Components.swift:8–31` |
| Theme switching | `AppearanceMode` (system/light/dark) → `.preferredColorScheme` at both app roots; user-selectable accent + `ChartStyle` (titanium/classic data ramps) re-skin all charts live | `StrandApp.swift:71`, `StrandiOSApp.swift:250–255`, `Appearance.swift` |
| Components | `StrandCard`, `MovaButton`, `StatePill`, `DayNavBar`, `ScreenScaffold`, chart/gauge primitives (`BevelGauge`, `Hypnogram`, `TrendChart`…) | `Packages/StrandDesign/…` |

**Coverage gaps that force downstream hardcoding** (this is where the fixed-pt debt originates):
no scaled *numeral* style (every score is fixed-pt), no widget/watch font tokens, no
device-class/size variants (iPad grid, watch case sizes), no extension-localization bridge, no
elevation/shadow scale.

### Android: `com.mova.ui` twin (`Theme.kt` / `PaletteTokens.kt`)

| Layer | Implementation | Evidence |
|---|---|---|
| Color tokens | `object Palette` → `PaletteTokens` Dark/Light/Classic; `Palette.active` is **snapshot state**, so a theme flip re-resolves all ~3,600 `Palette.*` reads in composables *and* Canvas draw scopes with no call-site changes | `Theme.kt:39–48, 579–584`, `PaletteTokens.kt:104–159` |
| Type scale | `MovaType` — same names/sizes as `StrandFont`, all in `.sp` → **auto-scales with system fontScale**; tabular figures via `fontFeatureSettings="tnum"` (Swift parity for `.monospacedDigit()`) | `Theme.kt:467–520` |
| Spacing/metrics | `Metrics` — `space2…space24`, `cardRadius=14`, `tileHeight=108`, `chartHeight=220`, `screenRowSpacing=20`, `screenPadding=24` | `Theme.kt:396–456` |
| Theme switching | `AppearancePrefs` (system/light/dark) → `isSystemInDarkTheme()`; status/nav-bar icon appearance follows; edge-to-edge via `setDecorFitsSystemWindows(false)` | `Theme.kt:572–600`, `MainActivity.kt:73` |
| Motion | `rememberReduceMotion()` reads `ANIMATOR_DURATION_SCALE` → gates ambient animation (13 sites) | `MovaMotion.kt:63–72` |

Parity note: the Android `Color(0x…)` count (**302**) is *not* scattered hardcoding — ~91% sits inside
`PaletteTokens.kt`/`Theme.kt` (token definitions) and widget palettes. Only ~8 real screen-level
hardcodes exist, each guarded by `Palette.isLight` or decorative context. The headline number would
misrepresent the architecture; distribution matters more than the count.

---

## 4. Dimension-by-dimension matrix

| Dimension | iOS + macOS app | iOS widgets | watchOS | Android app | Android widgets |
|---|---|---|---|---|---|
| D1 Tokens | **Dynamic** (~3,490 `StrandPalette.*` vs 9 raw `Color(red:`) | Dynamic (tokens) | Dynamic (tokens) | **Dynamic** (~3,604 `Palette.*` vs ~8 real literals) | Dynamic (dual-palette hex pairs) |
| D2 Dark/light | **Dynamic** — AppearanceMode + dynamic providers; watch pinned dark | Dynamic (tokens) | Static-dark (by design) | **Dynamic** — AppearancePrefs + token swap + bar-icon sync | Dynamic (pref + night-mode fallback) |
| D3 Text scaling | **Partially** — semantic styles scale; 215 fixed-pt call sites; global `.accessibility1` cap; one screen reflows | **Static** — 37 fixed-pt fonts (normal for widgets) | Static — fixed pt + `minimumScaleFactor` | **Dynamic-ish** — all text `.sp` (auto scale), but layout reflow only in 1 control; fixed-height tiles can clip | Partially — `.sp` scales at render; no size-aware type |
| D4 Layout adaptivity | **Dynamic** — ScreenScaffold viewport measure + 700pt iPad column; 56 GeometryReader/size-class sites | Dynamic (per-family views) | Partially (3/4 pages adaptive; glance ring fixed 52pt) | **Partially → Static** — 4 `BoxWithConstraints`, 1 `screenWidthDp` read; **no WindowSizeClass / two-pane / rail** | Partially — only chart bitmaps read `LocalSize` |
| D5 Orientation/window | iPhone portrait-locked; iPad all 4 orientations + column cap; macOS free-resize w/ 1000×700 min | n/a | n/a | **Static** — rotation allowed (no manifest lock) but **no landscape layout**; wide screens just stretch | n/a |
| D6 Localization | **Dynamic** — xcstrings ×12 locales, CI gate | **Static** — English-only (documented) | Partially — complications localized, app strings via catalog | **Dynamic** — 10 locales + in-app override; 2 real untranslated strings | Dynamic (follows app language via `uiString`) |
| D7 Accessibility | **Dynamic** — 511–580 a11y modifiers, hidden decorative icons, capped-but-present DT | Good labels | Good (complication labels, accentable) | **Partially** — 546 contentDescriptions, reduce-motion; **sub-48dp targets**, no imePadding | Good (opaque card, labels) |
| D8 Insets/edge-to-edge | Partially — `ignoresSafeArea` correct; only 1 `safeAreaInset` | n/a | n/a | **Dynamic** — measured nav-bar inset, edge-to-edge; **zero `imePadding`** | n/a |
| D9 Widget adaptivity | n/a | **Dynamic** — 6 families, rendering-mode aware | Complications adapt per family | n/a | **Partially** — no SizeMode.Responsive, fixed compositions |

---

## 5. Per-surface detail

### 5.1 Apple shared screens (`Strand/` — macOS ref impl, compiled into MOVAiOS)

`Strand/Screens/` holds ~130 SwiftUI files; **117 import StrandDesign**. Nearly every screen funnels
through `ScreenScaffold` (`ScreenScaffold.swift`), which measures the real viewport via a background
GeometryReader (the #1532 fix, `:89–97`) and caps iPad `.regular`-width content at a centered 700pt
column (`:68–70`). macOS window: `minWidth 1000 × minHeight 700`, `defaultSize 1180×820`
(`StrandApp.swift:70,95`).

#### Per-page table — major screens

| Screen | Dynamism notes |
|---|---|
| `StrandApp.swift` | Root: `preferredColorScheme(AppearanceMode)`, `dynamicTypeSize(…accessibility1)` cap `:80`, `.locale` env, window min/default size |
| `RootView.swift` | Sidebar shell; token background |
| `ScreenScaffold.swift` | **The** dynamism carrier: size-class column cap + measured viewport cap + `LocalizedStringKey` titles + platform-split padding |
| `TodayView.swift` | 27 fixed-pt fonts (numerals), 40 a11y labels, GeometryReader rings |
| `LiquidTodayView.swift` | 7 GeometryReaders incl. viewport-width fix `:1532`; 12 a11y labels |
| `SettingsView.swift` | 17 fixed-pt fonts, 56 a11y labels, AppearanceMode picker `:129` |
| `SleepView.swift` | Intentional literal night-sky gradient `Color(red:)` `:2268–2437` (scene, not chrome); 22 a11y labels |
| `WorkoutsView.swift` | `horizontalSizeClass` read `:98`; 3 GeometryReaders; 17 a11y labels |
| `TrendsView.swift` | `colorScheme` env passed into charts `:53,:423`; 15 a11y labels |
| `CoachView.swift` + `CoachSettingsView.swift` | 34 combined a11y labels |
| `WeeklyDigestView.swift` | **Exemplar**: branches layout on `dynamicTypeSize.isAccessibilitySize` — row heights, line limits, stroke widths `:227,306,601,648,671` |
| `TrendsReportView.swift` | Pins `.colorScheme = .dark` for off-screen export render `:217` — correct |
| `OnboardingWizard.swift` | 15 fixed-pt fonts; `Color.white` hero text over imagery `:1776` |
| `LiveWorkoutView.swift` | Only `.safeAreaInset` in the codebase `:80` |
| `MenuBarContent.swift` | Own `preferredColorScheme` wiring `:148` |
| `LiquidSky.swift` / `LiquidPrimitives.swift` | Sky reads `colorScheme` `:115,:266`; primitives use scheme-agnostic blend tints |
| `DisplayPerformanceMonitor.swift` | Reads size classes + `interfaceOrientation` + `safeAreaInsets` — telemetry only `:252–280` |
| ~95 card/sheet files (`StagesCard`, `JournalLogCard`, `LiftSession*`, `*Sheet`, `HostedCards`…) | Uniform `StrandCard`/`frostedCardSurface` + token padding/fonts; dynamism inherited from shared components |

#### Per-page table — remaining `Strand/Screens` files

Grouped: `AccountEntryCard, AddDeviceWizard, AppleHealthView, AppleWatchAboutView, AppleWatchSetupView,
AsleepDurationCard, AutomationsView, AutoWorkoutCard, BackupSyncView, BiofeedbackController,
BiofeedbackPrefs, BodyClockDialCard/Section, BreathingView, CaffeineLogCard, ChargeBreakdownFormat/Wiring,
CoachLauncherSheet, CoachMarkdownTheme, CoachPrompts, CompareView, ConsistencyCard, CoupledView,
DashboardCards, DataSourcesView, DevicesView, EditableLayoutList, EnergyView, FullDayChartView,
FusedRecordView, HealthAlertBanner, HealthView, HostedSyncView, HostedTrendCard, HoursVsNeededCard,
HowMovaWorksView, HRVSnapshotView, HydrationView, InsightsHubView, InsightsView, IntelligenceView,
IntervalTimerView, JournalLogCard, JournalReminderCard, KeyboardDismiss, LabBookView, LiftExercisePicking,
LiftLiveReadouts, LiftLogView, LiftProgramEditorSheet, LiftProgramImportSheet, LiftProgramItemSheet,
LiftSessionBar/DetailSheet/EditSheet/ExerciseSheet/View, LiveView, ManualWorkoutSheet, MarkerEditorView,
MetricExplorerView, MindSection, MovaLimitationsView, NightDetailCard, NightEfficiency,
NotificationSettingsView, PowerSavingView, ProfileAvatarView, RawDataCollectorView, RhythmView,
RRPacketObserver, ScoringGuideView, SkinTempCardsView, SleepCustomizationSheet, SleepDebtLedgerCard,
SleepHRChart, SleepModel, SleepResultChange, SmartAlarmView, StagesCard, StagesVsTypicalCard,
StorageView, StressCheckInCard, StressView, TestCentreView, TodayCustomizationMetadata/Sheet,
TrainingLoadCard/Chart, UpdatesInboxView, V5PillarHosts, VitalSignsSummary, WhatsNewView,
WorkoutDetailView, WorkoutSelectionScreen, WorkoutStartControl, XiaomiBandView` — all are
token-consuming `ScreenScaffold`/`StrandCard` clients; none defines its own color/spacing system;
dynamism = whatever the scaffold and tokens provide.

### 5.2 iOS app (MOVAiOS, `StrandiOS/`)

- `StrandiOS/App/StrandiOSApp.swift`: single WindowGroup; AppearanceMode → `preferredColorScheme` `:250`; `\.locale` env `:253`; **`.dynamicTypeSize(…accessibility1)` cap `:259`**; chart-style + accent injection `:254–255`.
- `RootTabView.swift`: native TabView + swipe-between-tabs `:111–126`; `safeAreaInset` for lift-session bar `:261`.
- `project.yml:418` `TARGETED_DEVICE_FAMILY: "1,2"` → iPhone + iPad. Orientations: **iPhone portrait-only** (`:299–300`), **iPad all four** (`:301–305`).
- Localization: shares `Strand/Resources/Localizable.xcstrings` (en + de/es/fr/it/nl/pl/pt-PT/ru/th/zh-Hans/zh-Hant); `StrandiOS/` proper has only 11 `Text("` sites; `String(localized:)` in quick actions + notifications.
- Only 2 `horizontalSizeClass` reads in all shared screens (`ScreenScaffold:33`, `WorkoutsView:98`) — the iPad story is "centered capped column," not multi-pane.

### 5.3 iOS widgets + Live Activities (`StrandiOSWidgets/`)

| Widget | Families | Timeline | Adaptivity |
|---|---|---|---|
| `MOVAWidget` | systemSmall/Medium/Large + accessoryCircular/Inline/Rectangular (`:435–438`) | 15-min + app-pushed reloads | Per-family `switch` on `\.widgetFamily` `:45`; **`.widgetRenderingMode` drops tints on lock screen** `:138–173`; ring diameter per family (40/72/88pt) |
| `HeartRateWidget` | systemMedium only `:259` | 15-min | Single fixed layout + trace |
| `StressWidget` | systemMedium only `:321` | 30-min | Single fixed layout |
| `CoachBriefWidget` | systemSmall + accessoryRectangular/Inline `:177–181` | 30-min | Per-family branch |
| `MOVALiveActivity`, `LiftLiveActivity`, `SyncLiveActivity` | Lock-screen banner + Dynamic Island regions | activity pushes | Banner vs island layouts; `activityBackgroundTint`/system-action tokens |

Colors: `StrandPalette` + `containerBackground(surfaceBase)` on all. Fonts: **37 raw
`.font(.system(size:))`** across the extension — no StrandFont widget variants exist (design-system
gap). **Not localized — deliberate**: `MOVAWidget.swift:157–161` documents that `String(localized:)`
in the extension resolves against the extension bundle and would silently render English; the catalog
isn't compiled in. Good VoiceOver: cells collapsed into labelled aggregates ("Charge, 68 percent").

### 5.4 watchOS (`MOVAWatch`, `MOVAWatchComplications`)

- `MOVAWatchApp.swift:43` — `.preferredColorScheme(.dark)`, hard-dark by design (and `Color(light:dark:)` resolves dark on watchOS anyway).
- `WatchRootView.swift:13–21` — page-style TabView (Glance/Breathe/Workout/Intervals), crown paging for free.
- `WatchGlanceView` — **fixed `ScoreRing` 52pt diameter / 6pt stroke** `:156–157` — same on 41mm and 49mm cases; fixed fonts + `minimumScaleFactor`.
- `WatchWorkoutView:30`, `WatchIntervalView:86,160`, `WatchBreatheView:82` — **GeometryReader-driven**; adapt to case size.
- `MOVAWatchComplication.swift` — families circular/corner/inline/rectangular `:458–463`, per-family views, `.widgetAccentable()` `:235,255,339`, own `Localizable.xcstrings` (complications **are** localized). Fixed-pt fonts throughout.

### 5.5 Android app (`com.mova.ui`, ~150 files)

Every screen funnels through `ScreenScaffold`/`LazyScreenScaffold` (`Components.kt:1237–1456`) with
fixed `28.dp` gutters and `Metrics.screenRowSpacing` rhythm — one scaffold change would reach all
~120 screens, but today the gutters are magic literals competing with `Metrics.screenPadding=24.dp`.

#### Per-page table — major screens

| Screen | Dynamism notes |
|---|---|
| `AppRoot.kt` | NavHost + `GlassBottomBar`; **measured** nav-bar inset `:542–546,1170–1171`; overlay mode replaces scaffold insets `:613–628` |
| `MainActivity.kt` | `attachBaseContext(AppLanguagePrefs.wrap)` `:61–63`; `setDecorFitsSystemWindows(false)` `:73` |
| `Components.kt` | Scaffolds (28.dp literal gutters `:1281,1447`); `SegmentedPillControl` scrolls when `fontScale > 1f` `:625` — the lone font-scale layout branch; 36.dp-tall control `:638` |
| `TodayScreen.kt` | `BoxWithConstraints` hero rings clamp 90–112.dp on narrow screens `:3062–3079`; `HeaderClusterControl=36.dp` `:2569` (sub-48dp); `Color.White` header cluster `:2384–2475` |
| `SettingsScreen.kt` | Language picker iterates `AppLanguage.entries` `:1734`; `BoxWithConstraints` drag pickers `:4580,4622` |
| `WorkoutsScreen.kt` | `BoxWithConstraints` heatmap cells `:847–856`; localized weekday labels; canvas `contentDescription` `:857` |
| `SleepStageBreakdownUi.kt` | `screenWidthDp`-derived axis label count `:245` — rare `LocalConfiguration` use |
| `BackgroundImage.kt` | Photo backdrop, decorative-only (`clearAndSetSemantics` `:273`); FILL/FIT/STRETCH/TILE — adapts to any screen |
| `BottomBarStyle.kt` | User 1–2× bar scale `:25` — accessibility-leaning size affordance |
| `AppLanguage.kt` | Context-wrap locale owner `:50–59`; Thai Buddhist-calendar guard `:87–93` |
| `LiveScreen`/`LiveSessionScreen`/`LiveWorkoutScreen` | `navigationBarsPadding` on bottom rows |
| `OnboardingScreen.kt` | `statusBarsPadding()+navigationBarsPadding()` `:164–165` |
| All other ~120 screens (Sleep, Health, Stress, Trends, Insights, Intelligence, Coach*, Breathe, Hydration, Energy, Devices, Journal, Marker, Compare, Intervals, LabBook, Hrv, FullDay, Fused, Steps, Notifications, Automations, DataSources, BackupSync, HostedSync, HowMovaWorks, MovaLimitations, UpdatesInbox, WhoopModelComparison…) | Uniform scaffold+token+`uiString` consumers — inherit both the dynamism and the fixed-rhythm constraints |

### 5.6 Android widgets (`com.mova.widget`)

| Widget | Declared size (XML) | Resize | Size-adaptive? | Theme-aware? |
|---|---|---|---|---|
| `MovaGlanceWidget` | 180×110dp, 2×2 cells | h+v | **No** — fixed composition | Yes (dual palette) |
| `MovaCompactGlanceWidget` | 140×88dp, 2×1 cells | h+v | **No** | Yes |
| `HrGlanceWidget` | 250×110dp, 4×2 cells | h+v | **Partial** — `LocalSize.current` sizes the chart bitmap only (`:124`) | Yes |
| `StressGlanceWidget` | 250×110dp, 4×2 cells | h+v | **Partial** — same pattern (`:123`) | Yes |
| `CoachBriefGlanceWidget` | 140×140dp, 2×2 cells | h+v | **No** — caps brief at 4 lines | Yes |

Theme: `WidgetTheme.isDark` (`:20–28`) reads app `theme.appearance` pref, falls back to
`UI_MODE_NIGHT_MASK`. Palettes are hardcoded hex pairs per widget (opaque card surface `0xFF0A1322` /
`0xFFF4F1EA` — legible on any wallpaper; not Material-You-dynamic). All text fixed `.sp` (system
fontScale applies at render, but nothing adapts layout to it). Updates: push-only on 4 widgets
(`updatePeriodMillis=0`); CoachBrief polls 30-min. Locale: follows the in-app override via `uiString()`
(`UiStrings.kt:15`) — but **no `res/xml/locales_config.xml`**, so Android 13+ per-app language is not
wired into the system picker.

### 5.7 Android resources / manifest surface

- `res/values*`: default (English, 3,045 strings) + de/es/fr/it/nl/pl/pt-rPT/ru/th/zh — **10 locales**; every locale ships `strings.xml` + `steps_view.xml`. **No `values-night`** (dark handled in code).
- `AndroidManifest.xml`: `supportsRtl="true"` `:180`; **no** `screenOrientation` (rotation allowed), **no** `configChanges` (recreation), **no** `resizeableActivity`, **no** `localesConfig`. Adaptive icons via `mipmap-anydpi-v26` + runtime `activity-alias` swap `:216–242`.
- RTL is *declared* but no RTL locale (ar/he/fa) ships → untested surface.

---

## 6. Cross-platform parity observations

| Area | State |
|---|---|
| Token architecture | **Parity by design** — `StrandPalette` ↔ `Palette`, `StrandFont` ↔ `MovaType`, `MovaMetrics` ↔ `Metrics`, `ChartStyle`/`SleepChartStyle` rawValues + keys byte-identical (`.movabak` boundary respected) |
| Light theme | Both platforms shipped the "Warm Paper" set with the same token names/order |
| Language picker | Android exposes 9 locales + System; **Russian exists in `values-ru` (3,044 strings) but is missing from `AppLanguage`** → unreachable in-app. iOS ships 12 locale catalogs incl. zh-Hant |
| Orientation policy | **Asymmetric**: iOS portrait-locks iPhone; Android allows rotation but has no landscape layouts — landscape Android is untested surface, wide screens just stretch |
| Widget feature parity | iOS `MOVAWidget` covers 6 families incl. lock-screen; Android splits into 2 fixed-size picker entries and can't offer lock-screen widgets. iOS widgets English-only; Android widgets follow app language |
| Numerole scaling | Both fix numerals at point sizes — iOS caps Dynamic Type app-wide at `.accessibility1`; Android relies on `.sp` scaling but keeps fixed-height tiles (same geometry-vs-text trade-off, different mitigation) |

---

## 7. Benchmark vs worldwide best practice

| Practice | Where it comes from | MOVA state |
|---|---|---|
| Semantic color tokens, both schemes | Apple semantic colors; M3 `colorScheme` | ✅ Exceeds — dual-provider tokens + user accent + chart-style re-skinning |
| Type *styles*, not sizes | HIG Typography; M3 type scale | ⚠️ Partial — semantic styles exist and scale, but every numeral is fixed-pt (~286 Apple sites; Android all-`.sp` is fine at font level) |
| Layout adapts at text-size extremes | HIG "adjust layout at large font sizes"; WCAG 1.4.4 | ⚠️ Partial — iOS caps at `.accessibility1` (never reaches AX2–AX5); only `WeeklyDigestView` + `Components.swift:421–445` reflow; Android fixed-height tiles can clip |
| Breakpoint-aware layouts | M3 breakpoints; Apple size classes | ⚠️ iOS: capped column on iPad — acceptable but minimal. Android: **no `WindowSizeClass`, no rail, no two-pane** — below the M3 bar that enterprise apps (Fitbit, Garmin Connect, Health Connect apps) meet on tablets |
| Orientation | HIG: "resize well even if locked"; Android 16 ignores locks ≥600dp | ✅ Allowed/declared correctly on both; ⚠️ Android landscape unhandled in layout |
| Touch targets ≥ 44pt / 48dp | HIG 44×44pt; Material 48×48dp; WCAG 2.5.8 (24px min) | ⚠️ iOS `controlHeight=48` ok; **Android has 36.dp interactive discs and `minHitTarget=44.dp` (the iOS value)** |
| Keyboard/IME insets | Material edge-to-edge guidance | ❌ Android: **zero `imePadding`** — input sheets can be covered |
| Per-app language (API 33+) | `locales_config.xml` | ⚠️ Custom in-app override works (incl. widgets) but is invisible to the system picker |
| Widget size responsiveness | Glance `SizeMode.Responsive`; WidgetKit families | ⚠️ iOS excellent (6 families + rendering-mode); Android fixed compositions |
| Material You / wallpaper-aware widgets | Glance `glanceThemeAware`/`GlanceTheme.colors` | ➖ Deliberately not adopted — opaque MOVA card over any wallpaper (consistent brand, defensible) |
| Reduce motion | `ReduceMotion` env / `ANIMATOR_DURATION_SCALE` | ✅ Android wired (13 sites); iOS `MovaMotion` exists |
| Strings: zero unlocalized literals | i18n gate | ✅ iOS CI-enforced; Android has 6 real misses (2×"to", 4×MarkerEditor LinkText) |
| Launch-theme correctness | themes.xml `windowBackground` | ⚠️ Android window bg hardcoded dark → flash for light-theme users; stale "dark-only" comment |
| Widget localization | catalog in extension targets | ❌ iOS widgets/complication-app English-only (complications excepted — they have their own catalog) |

Enterprise pattern check — what apps like WHOOP, Oura, Fitbit, Garmin Connect, Apple Health do that
MOVA matches: portrait-first phone UX, token systems, dark-first with a real light theme, localized
wide. What they do that MOVA does not: **scale the whole UI including numerals with text size**
(Apple Health reflows), **ship tablet/large-screen layouts** (Fitbit/Garmin on Android tablets use
pane layouts; Oura has iPad-specific layouts), and **integrate system per-app language** on Android.

---

## 8. Findings — ranked

Severity: **High** = user-visible defect or platform-guideline violation; **Medium** = real gap vs
best practice or untested surface; **Low** = cosmetic/debt.

| # | Sev | Finding | Evidence |
|---|---|---|---|
| F1 | **High** | Android text fields can be covered by the keyboard — edge-to-edge is on but **no `imePadding` anywhere** (Coach composer, journal entry, marker editor) | grep `imePadding` → 0 hits; `MainActivity.kt:73` |
| F2 | **High** | Russian is fully translated (`values-ru` 3,044 strings) but **absent from `AppLanguage`** → unreachable in the picker; only works via system locale | `AppLanguage.kt:15–32`, `SettingsScreen.kt:1734`, `values-ru/strings.xml` |
| F3 | **High** | Android has **zero adaptive-layout handling** — no `WindowSizeClass`/two-pane/rail; on tablets, foldables, multi-window and landscape every screen is a stretched single column with 28.dp gutters | `Components.kt:1237–1456`; 0 hits for `WindowSizeClass`/`calculateWindowSizeClass` |
| F4 | **High** | Android touch targets below 48dp guideline: 36.dp header discs, `iconButton=36.dp`, segmented control 36.dp tall; `MovaButtonMetrics.minHitTarget=44.dp` is the *iOS* 44pt value, not Android's 48dp | `TodayScreen.kt:2569`, `Theme.kt:429`, `Components.kt:638`, `MovaButton.kt:77` |
| F5 | **Medium** | iOS Dynamic Type is **capped at `.accessibility1`** app-wide — AX2–AX5 users get no further scaling; combined with fixed-pt numerals + fixed `tileHeight/chartHeight`, large-text users hit a hard ceiling | `StrandApp.swift:80`, `StrandiOS/App/StrandiOSApp.swift:259`, `Components.swift:14–31` |
| F6 | **Medium** | ~286 fixed-point font call sites on Apple platforms (215 `Strand/` + 37 widgets + ~12 watch + StrandDesign numerals); `StrandFont.rounded/number/display` have no `UIFontMetrics` variant — `overlineScaled` proves the pattern exists | `Typography.swift:19–91`; counts §A |
| F7 | **Medium** | iOS widgets are English-only by design — `String(localized:)` in the extension resolves to English silently; catalog isn't in the extension bundle | `MOVAWidget.swift:157–161` |
| F8 | **Medium** | Android `windowBackground` hardcoded dark (`#FF060A08`) → dark launch flash for light-theme users; stale "design system is dark-only" comment | `themes.xml:18`, `colors.xml:5`, `MainActivity.kt:57` |
| F9 | **Medium** | Theme-invariant `Color.White` header/scene text on ~11 Android screens — legible only because the scenic backdrop is kept dark; a light `BackgroundImage` photo washes it out | `TodayScreen.kt:2384–2475`, `SleepScreen.kt:1324`, `HealthScreen.kt:932`, `WorkoutsScreen.kt:758`, `CoupledScreen.kt:400`, … |
| F10 | **Medium** | Watch glance ring fixed at 52pt across 41/45/49mm cases; fixed fonts with only `minimumScaleFactor` | `WatchGlanceView.swift:156–157` |
| F11 | **Medium** | No `locales_config.xml` → Android 13+ per-app language unaware of the app's own override; RTL declared but no RTL locale ships (untested) | manifest `:180`; `AppLanguage.kt` |
| F12 | **Medium** | Android widgets: no `SizeMode.Responsive`; resizable but layouts never change; only chart bitmaps size to `LocalSize` | `HrGlanceWidget.kt:124`, `StressGlanceWidget.kt:123` |
| F13 | **Low** | Two competing screen-padding values on Android: `Metrics.screenPadding=24.dp` exists but scaffolds inline `28.dp` | `Theme.kt:421`, `Components.kt:1281,1447` |
| F14 | **Low** | Stray palette bypasses on Apple: `TodayView.swift:5593` red, `SleepView` night-sky literals (intentional scene), `WorkoutDetailView.swift:725–727`, `SettingsView.swift:1105`, `FusedRecordView.swift:217`; a token lint was proposed but not enforced | cited lines |
| F15 | **Low** | 6 real unlocalized Android strings: `Text("to")` ×2 (`NotificationsSettingsScreen.kt:459`, `AutomationsScreen.kt:310`); `MarkerEditorScreen.kt:170,178,196,268` LinkText | cited lines |
| F16 | **Low** | Literal padding/size drift alongside token scales on both platforms (~560 `.padding(` + 251 fixed-width `.frame` Swift; ~2,407 `.dp` literals Kotlin) — mostly small glyph geometry, cosmetic | counts §A |
| F17 | **Low** | iOS: single `.safeAreaInset` (`LiveWorkoutView:80`); only 2 `horizontalSizeClass` reads — iPad is a capped column, not an iPad layout | `ScreenScaffold.swift:33`, `WorkoutsView.swift:98` |

---

## 9. Recommendations — prioritized roadmap

Ordered by leverage; each item is independently shippable.

**P0 — fix real defects (small, high-value)**
1. **Android: add `imePadding`** to input-bearing sheets (Coach composer, journal, marker editor) or `adjustResize` — one-line class fix, removes keyboard occlusion (F1).
2. **Android: add `RUSSIAN` to `AppLanguage`** — the translations already exist; one enum entry unblocks them (F2).
3. **Android: raise interactive minimums to 48dp** — `iconButton`, `HeaderClusterControl`, `SegmentedPillControl`, `minHitTarget` (F4). iOS value is 44pt — the Kotlin twin carrying 44 is a parity-translation bug in spirit if not in bytes.
4. **Android: `locales_config.xml` + `windowBackground` split** — declare the 10 locales for API 33+ per-app language; make the launch window background theme-aware (or a neutral surface) to kill the dark flash (F8, F11).
5. **Android: route the 6 stray literals through `uiString`** (F15).

**P1 — close the text-scaling gap (the biggest *systematic* deficit)**
6. **Apple: add metrics-scaled numeral styles** — extend `overlineScaled`'s `UIFontMetrics` pattern into `StrandFont.rounded/number/display` scaled variants, migrate the 215 call sites by cohort (headline scores first). Keep the `.accessibility1` cap only where geometry truly can't reflow (gauges), and pair it with a `dynamicTypeSize` layout branch like `WeeklyDigestView`'s (F5, F6).
7. **Android: audit fixed-height tiles at fontScale > 1.3** — `Metrics.tileHeight=108`/`chartHeight=220` don't grow; decide per-component grow-vs-scroll like `SegmentedPillControl` already does (F-android-D3).

**P2 — layout adaptivity (the tablet/foldable story)**
8. **Android: introduce `WindowSizeClass` at the scaffold level** — the scaffolds are the one change point for ~120 screens: cap readable width (~600–700dp, matching the iOS 700pt precedent), then graduate Today/Explore to two-pane where density warrants. No per-screen work required for step 1 (F3).
9. **iOS/iPad: second column or card grid on `.regular` width** instead of only the 700pt cap (F17).
10. **Android landscape pass** — today rotation is allowed with no landscape design; either verify screens are usable or lock portrait deliberately on phones (F-android-D5).

**P3 — widget & watch completion**
11. **iOS widget localization** — ship the catalog into the extension (or a shared strings module) and retire the documented English-only limitation (F7).
12. **Android widget `SizeMode.Responsive`** — at minimum, branch row/pane composition at 2-cell breakpoints; HR/Stress already have `LocalSize` plumbing to extend (F12).
13. **Watch glance ring sized by `WKInterfaceDevice.screenBounds`** or GeometryReader like the sibling pages (F10).
14. **RTL smoke pass** — `supportsRtl=true` is untested; one ar/he QA pass before claiming it (F11).

**P4 — hygiene**
15. Token-lint CI rule mirroring `i18n_audit.py` for palette bypasses (F14) and competing padding constants (F13).
16. Extend `StrandDesign`/`Theme.kt` with the missing tokens this audit identified: scaled numerals, widget/watch type sizes, an Android `screenPadding` decision, elevation/opacity scale.

---

## Appendix A — raw quantitative evidence

### Apple platforms

| Metric | Count | Note |
|---|---|---|
| `import StrandDesign` in `Strand/` | 117 of ~130 view files | token-system reach |
| `StrandPalette.*` references | ~3,490 | vs **9** `Color(red:` app-level literals |
| `.font(.system(size:` total | **286** | Strand 215 (62 files) · widgets 37 · watch ~12 · design pkg rest |
| `dynamicTypeSize` uses | 14 | root cap + WeeklyDigest + Components + ChargeSyncIndicator |
| `horizontalSizeClass`/`sizeClass` | 14 hits; 2 screen-level reads | |
| `GeometryReader` | 50 in `Strand/` + scaffold + 3 watch | |
| accessibility modifiers | 511 (`Strand/`) / ~580 repo-wide | in 81 files |
| `Text("` literals | 1,099 in `Strand/` | all `LocalizedStringKey` catalog keys |
| `.padding(` / `.frame(width: N)` | ~560 / ~251 | literal spacing/geometry drift |
| Localizable.xcstrings locales | en + de/es/fr/it/nl/pl/pt-PT/ru/th/zh-Hans/zh-Hant (12) | `i18n-coverage.yml` CI gate |
| `preferredColorScheme`/`colorScheme` env | 53 | most `.dark` hits are `#Preview`s |
| `UISupportedInterfaceOrientations` | iPhone: portrait · iPad: all four | `project.yml:299–305` |
| `TARGETED_DEVICE_FAMILY` | `"1,2"` (iPhone+iPad); `"4"` watch | `project.yml:418,542,587` |

### Android

| Metric | Count | Note |
|---|---|---|
| `Palette.*` / `MovaType`/`Metrics` refs in `ui/` | ~5,871 (`Palette.*` 3,604) | token-system reach |
| `Color(0x` occurrences | 302 | ~91% inside `PaletteTokens.kt`/`Theme.kt`/widget palettes; ~8 real screen literals |
| `.dp` literals in `ui/` | ~2,407 | vs token refs — includes legitimate small geometry |
| `.sp` literals | 59 | mostly inside `MovaType`; **zero** `dp`-for-font misuse |
| `stringResource(` + `uiString(` | 353 + ~2,566 | vs **40** `Text("` literals (mostly glyphs/units) |
| `contentDescription` | 546 | + ~400 `semantics` |
| `WindowSizeClass`/`BoxWithConstraints`/`LocalConfiguration` | 0 / 4 / 2 | the layout-adaptivity gap |
| `imePadding` | **0** | |
| Inset handling (`statusBars/navigationBars/WindowInsets`) | 18 sites | correctly placed |
| `res/values-*` locales | 10 + default | + `steps_view.xml` per locale; no `values-night` |
| `supportsRtl` | `true` | no RTL locale ships |
| Widget `LocalSize` reads | 2 (Hr, Stress) | bitmap sizing only |
| `SizeMode.Responsive` | 0 | |

## Appendix B — what could not be verified statically

- Actual rendering at `.accessibility1` cap and at Android `fontScale ≥ 1.3` (clipping vs reflow) — needs device runs per HIG "verify at largest accessibility sizes."
- Android landscape usability on a real tablet/foldable.
- Whether all 286 fixed-pt fonts are deliberate (gauge geometry) or legacy drift — needs a per-site triage.
- White-on-scene legibility under a light user `BackgroundImage` photo (F9) — needs a visual pass.
- BLE-adjacent UI states (live HR charts) on real straps — out of scope per the BLE validation rule.

---

*Audit produced by static analysis only; no app target was compiled and no rendering was verified —
per the repo's own CI-gap warning, `swift-packages` does not compile app targets and nothing here
changes that. All file:line references are against `main@95b002d9b`.*
