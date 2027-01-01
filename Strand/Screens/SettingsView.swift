import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers
import PhotosUI
import StrandDesign
import StrandAnalytics
import WhoopStore
// #174: the R22 card reads the flag COUNT off `Whoop5Config.enableR22Sequence` rather than restating it —
// the hardcoded "15" outlived the sequence growing to 16 and declared success a flag early.
import WhoopProtocol

/// Settings — profile (powers zones / calories / recovery), strap connection, and about.
/// iOS draws the Neo group pages (StrandiOS/Neo/Settings*.swift) when the Neo design is on, and
/// falls back to the same grouped cards the Mac shows when it's off.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    // spec 036 FR-14: no `@EnvironmentObject var live` here — a strap publishes ~1 Hz and used to
    // rebuild this whole page per packet. The strap card subscribes through `SettingsLiveHost`
    // below; nothing else on Settings reads LiveState.
    @EnvironmentObject var profile: ProfileStore
    #if os(iOS)
    /// Opens straight on one group's page instead of the top page.
    private let section: SettingsGroup?

    init(section: SettingsGroup? = nil) { self.section = section }
    #endif

    /// Profile-photo picker selection (PhotosUI). Cleared back to nil once the bytes are loaded.
    @State private var avatarPickerItem: PhotosPickerItem?

    /// Custom background image (#custom-background). The store owns the decoded image + toggles; the
    /// picker selection + the file-importer flag are local UI state.
    @ObservedObject private var backgroundStore = BackgroundImageStore.shared
    @State private var backgroundPickerItem: PhotosPickerItem?
    @State private var showBackgroundFileImporter = false

    /// Backup, restore, the CSV exports and the Charge recalibration, with their alerts.
    @StateObject private var data = SettingsDataActions()

    /// #174: set when the deep-data switch is turned OFF, so the app can OFFER to clear the flags on the
    /// strap instead of silently leaving them set. The switch alone has never written anything in either
    /// direction — it gates sends — so turning it off used to change nothing on the hardware while reading
    /// like an undo. Asking is the right shape rather than writing automatically: the strap may not be
    /// connected, and a write to bonded hardware is not something a toggle should do unannounced.

    /// #103 opt-in: surfaces the WHOOP 5/MG `spo2_candidate_82` nightly mean in the Blood Oxygen tile
    /// as a "strap estimate (unverified)" fallback when no calibrated `spo2Pct` exists. Display-only —
    /// writes nothing to the strap. See [PuffinFlags.spo2CandidateDisplayKey].
    @AppStorage(PuffinFlags.spo2CandidateDisplayKey) private var spo2CandidateDisplayEnabled = false
    @AppStorage(AppModel.ouraAllDayLiveHRKey) private var ouraAllDayLiveHREnabled = false   // item 27

    /// #1545 opt-in: score Effort with Banister's exponential TRIMP instead of Edwards' heart-rate zones.
    /// Default OFF — it re-scores the whole window against a different recipe. See
    /// [PuffinFlags.banisterEffortKey].
    @AppStorage(PuffinFlags.banisterEffortKey) private var banisterEffortEnabled = false

    /// Opt-in "Continuous HRV capture" (off by default) — holds the dense realtime stream armed 24/7 so
    /// the strap banks beat-to-beat R-R for better overnight HRV/recovery/sleep, at a battery cost.
    /// See [PuffinFlags.keepRealtimeForDataKey].
    @AppStorage(PuffinFlags.keepRealtimeForDataKey) private var continuousHrvEnabled = false

    /// #927 "Overnight only" refinement of Continuous HRV capture (off by default): arm the stream only
    /// inside the nightly quiet-hours window instead of 24/7. Composed with the base toggle (base on +
    /// this off = ALWAYS, the pre-#927 behaviour); existing installs are pinned to OFF by
    /// `PuffinFlags.migrateContinuousHrvOvernightDefault()` at launch, so they still see no change.
    ///
    /// The `@AppStorage` default MUST match `PuffinFlags.continuousHrvOvernightOnlyEnabled` (#1008).
    /// They read the same key by different routes, so a mismatch shows the toggle OFF on a fresh install
    /// while capture is actually overnight-only — and a user "correcting" that would write an explicit
    /// false and get the 24/7 behaviour they were trying to avoid.
    @AppStorage(PuffinFlags.continuousHrvOvernightOnlyKey) private var continuousHrvOvernightOnly = true

    // #477 Power saving moved OUT of this screen into `PowerSavingView` — a first-class More row on
    // iPhone and its own sidebar item on macOS. Its `@AppStorage`
    // keys live there now; nothing here reads them.

    /// "Sleep staging (V2)" (ON by default, promoted after the 44-subject cross-subject
    /// benchmark). When on, detected nights are re-staged with `SleepStagerV2` (the transparent
    /// cardiorespiratory recipe) instead of the older V1 stager. Read at the staging call site in
    /// `Repository`. See [PuffinFlags.sleepStagerV2Key].
    @AppStorage(PuffinFlags.sleepStagerV2Key) private var sleepStagerV2Enabled = true

    /// "Motion-aware wake refinement" (#364 follow-up, OFF by default). A post-pass over the already-staged
    /// hypnogram: reclassifies a scored WAKE segment to `light` when its per-minute step-tick cadence shows
    /// no locomotion and its per-minute gravity posture is stable outside a minority of isolated burst
    /// minutes. Self-gates on OBSERVED gravity + step density (#345) — a no-op on a sparse night (e.g.
    /// WHOOP 4.0) regardless of this switch. See [PuffinFlags.motionAwareWakeKey].
    @AppStorage(PuffinFlags.motionAwareWakeKey) private var motionAwareWakeEnabled = false

    // Display preferences. `units.system` remains the body-measurement choice for compatibility;
    // exercise distance/pace can override it independently. Stored data is always SI.
    /// #1821: Clock format. Defaults to `.system`, so upgrading changes nobody's displayed times.
    /// #1841: shared with Android by name and meaning; each platform keeps its own store. Default FALSE
    /// on Apple (Android defaults true) because the system behaviour may not fire on our
    /// `NavigationStack(path:)` tabs — see RootTabView.
    /// The Coach master switch, under the same `mova.` key Android writes. Default ON, so nothing changes
    /// for an install that never opens this row. Read by `RootTabView` (the tab), Today (the launcher card)
    /// and `CoachBriefScheduler` (the daily background brief).
    @AppStorage("mova.coachEnabled") private var coachEnabled = true
    @AppStorage(ClockFormatPreference.defaultsKey)
    private var clockFormatRaw = ClockFormatPreference.system.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""   // #1846
    // Effort display scale (#268). Display-only — Effort stays stored 0–100, this only chooses whether
    // it's shown on MOVA's 0–100 axis or WHOOP's 0–21 Day Strain axis.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.trendChartStyleKey) private var trendChartStyleRaw = TrendChartStyle.line.rawValue
    @AppStorage(UnitPrefs.hrvWindowKey) private var hrvWindowRaw = HrvWindow.whole.rawValue
    @AppStorage(DayCycleMode.storageKey) private var dayCycleModeRaw = DayCycleMode.sleepOnset.rawValue
    // Light/Dark/System theme. Read by both app roots' .preferredColorScheme; default follows the OS.
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue
    #if os(iOS)
    /// The iPhone-only interface pick — Neo (character-led) or Classic. Always false on macOS.
    @AppStorage(NeoDesign.storageKey) private var neoDesign = true
    #endif
    // App-owned copy language. Apple binds a bundle localization at process launch, so this writes the
    // standard AppleLanguages override and takes effect after the user reopens MOVA.
    @AppStorage(AppLanguage.storageKey) private var appLanguageRaw = AppLanguage.system.rawValue
    // Chart colour style: Titanium (brand) or Classic (throwback red→green). Re-colours gauges + charts.
    @AppStorage(ChartStyle.storageKey) private var chartStyleRaw = ChartStyle.titanium.rawValue
    // Sleep tab stage-CHART shape: Classic per-stage rows, or the WHOOP-style stepped hypnogram Filled/Ribbon.
    @AppStorage(SleepChartStyle.storageKey) private var sleepChartStyleRaw = SleepChartStyle.classic.rawValue
    // Chrome accent colour (mint / WHOOP blue / custom). Chrome only — never the data colour worlds.
    @AppStorage(AccentColor.storageKey) private var accentRaw = AccentColor.mint.rawValue
    @AppStorage(AccentColor.customHexKey) private var accentCustomHex = AccentColor.defaultCustomHex
    // Day-cycle scene backdrop behind Today (#698). Default ON. Off swaps the scene for a plain dark
    // canvas. TodayView reads the same key to gate its SceneScreenBackground.
    @AppStorage(SceneBackgroundPrefs.enabledKey) private var showDayCycleBackground = true
    // "Sky behind cards" (default ON): extend the day-cycle sky behind the whole Today scroll so
    // Card transparency reveals it under every card. User-toggleable below. Mirrors Kotlin MovaPrefs.skyBehindCards.
    @AppStorage(SkyBehindCardsPrefs.enabledKey) private var skyBehindCards = true
    // Card-surface opacity percent (100 = solid). Reactive — moving the slider live-updates every card.
    @AppStorage(CardAppearancePrefs.opacityKey) private var cardOpacityPercent = CardAppearancePrefs.defaultPercent
    // "Reduce motion in MOVA" (default OFF): pose every looping animation still and stop the decorative
    // tilt sensor, without needing system Low Power Mode or system Reduce Motion. Apple-only so far —
    // Android has no such toggle yet and its gate reads two signals, not three (#941).
    @AppStorage(QuietMotionPrefs.enabledKey) private var quietMotion = false
    // Living score rings: the breathing, glowing Charge/Effort/Rest rings. Default ON; off draws the
    // still gauges everywhere a score ring shows. Mirrors `MovaPrefs.livingRings` on Android.
    @AppStorage(LivingRingsPrefs.enabledKey) private var livingRings = LivingRingsPrefs.defaultEnabled
    // Subordinate motion-effect switch — only reachable while the living rings are on. The rings still
    // breathe on their own with it off; it only drops the phone's influence.
    @AppStorage(OrganicScoreMotionPrefs.reactsToMovementKey)
    private var reactsToMovement = OrganicScoreMotionPrefs.reactsToMovementDefault
    // Hydration tracker (opt-in, MVP). Default OFF — when off the hydration dashboard card + detail are
    // hidden. Mirrors the Android pref so the toggle reads the same on both platforms.
    @AppStorage(HydrationStore.enabledKey) private var hydrationEnabled = false

    /// Opt-in "Auto-detect workouts" (default OFF). When ON, Today scans the last day or two of HR for a
    /// sustained-elevated window and offers — via a single dismissible card — to save it as a workout.
    /// Spec 023: tri-state mode lives under `PuffinFlags.autoWorkoutModeKey` and is read/written
    /// through `PuffinFlags.autoWorkoutMode` / `setAutoWorkoutMode` — the legacy Bool stays in lockstep
    /// for stale consumers (backup whitelist, paired builds).

    /// "Journal reminder" (#627, default ON). When ON, Today shows the persistent journal widget
    /// (last-7-days strip + tap-through). Mirrors the Android `MovaPrefs.KEY_JOURNAL_REMINDER_ENABLED`.
    @AppStorage(PuffinFlags.journalReminderKey) private var journalReminderEnabled = true

    /// Opt-in "Keep screen on during a workout" (default OFF, #703). When ON, the live-workout view
    /// holds the screen awake while a manual recording is running so you can glance at your live HR
    /// without the device dimming. The live-workout view reads this same key. The string is shared
    /// verbatim with the Android twin (SharedPreferences "workoutKeepScreenOn").
    @AppStorage("workoutKeepScreenOn") private var workoutKeepScreenOn = false

    /// The strap model the user last picked (same key the scan pickers write). Gates the WHOOP 4.0-only
    /// rename control in the strap card — renaming uses the Harvard command set, which a 5/MG doesn't share.
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    /// Draft text for the strap-rename field (strap card). Empty placeholder; never pre-seeded so the
    /// current name stays visible separately above it.
    @State private var strapNameDraft = ""

    /// Whether to surface the WHOOP 5/MG-only probes (puffin/R22/broadcast-HR/frame-capture). Gated so a
    /// confident 4.0 owner never sees 5/MG controls that can't touch their strap (#22). The model
    /// preference DEFAULTS to whoop4, so we deliberately do NOT hide on the raw default alone — the same
    /// `"selectedWhoopModel"` key is rewritten to the family that actually advertised when a strap
    /// connects (BLEManager, PR#195), so a real 5/MG owner who never opened the model picker still flips
    /// this true the moment their strap is discovered. We hide the 5/MG block only when the user is
    /// confidently on a 4.0 (pref says whoop4 AND nothing 5/MG is connected). The always-on raw-CSV
    /// diagnostic stays visible on every model regardless.
    private var showFiveMGControls: Bool {
        selectedWhoopModelRaw == WhoopModel.whoop5mg.rawValue
    }

    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: unitSystem, override: distanceSystemRaw)
    }
    private var distanceSystemBinding: Binding<String> {
        Binding(get: { distanceUnitSystem.rawValue }, set: { distanceSystemRaw = $0 })
    }

    /// Confirm gate for the "Recalibrate Charge baseline" action (it re-learns the HRV anchor from tonight).
    @State private var showRecalibrateConfirm = false

    /// "What's New" changelog sheet, reachable any time from About.
    @State private var showWhatsNew = false

    /// "How your scores work" explainer sheet, reachable any time from About.
    @State private var showScoringGuide = false

    /// "How MOVA works" primer sheet (the four-section explainability primer), reachable any
    /// time from About — covers how sleep is sorted, how scores + calibration work, what
    /// recording means, and where the provenance badges come from.
    @State private var showHowMovaWorks = false

    /// "Set up Apple Watch" sheet: the honest watch onboarding flow (what it's great at, where
    /// it's lighter, then the Health permission request). Presented from the About page's primary
    /// action. iOS does the real HealthKit request; macOS reads as an iPhone-only step.
    @State private var showAppleWatchSetup = false

    /// Steps-estimate calibration sheet (WHOOP 4.0). Reached from the Profile card's "Steps estimate"
    /// tap-through; explains the estimate, shows the current fit + a recent estimated-vs-phone table,
    /// and offers a manual coefficient override. See [StepsCalibrationSheet].
    @State private var showStepsCalibration = false

    @State private var showHostedSync = false

    /// Whether the "Advanced" disclosure (Recovery, Backup &
    /// restore) is expanded. Default FALSE so a first-run user lands on the handful of everyday
    /// sections (profile, units, appearance, strap, features) instead of the full wall of 11 cards
    /// (S3). Nothing is removed; every section below stays one tap away by expanding this group.
    /// Persisted so it remembers the user's choice; mirrors the Android `mova.settingsAdvancedOpen` key.
    @AppStorage(SettingsDisclosureDefaults.advancedOpenKey) private var advancedOpen = SettingsDisclosureDefaults.advancedOpenDefault

    @ViewBuilder var body: some View {
        #if os(iOS)
        if NeoDesign.enabled {
            SettingsRoot(model: model, section: section)
        } else {
            classicBody
        }
        #else
        classicBody
        #endif
    }

    private var classicBody: some View {
        ScreenScaffold(title: "Settings",
                       subtitle: "Your numbers, your strap, and how MOVA works. All on \(Platform.deviceNounPhrase).",
                       // The day-of-sky liquid backdrop, matching Today / Health / Sleep / Trends / Devices:
                       // a fixed, full-bleed time-of-day sky behind the scroll content (it does not scroll).
                       // Settings' own frosted cards sit on the dark canvas below the sky band, unchanged.
                       topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: MovaMetrics.sectionSpacing) {
                // Everyday sections stay expanded (S3): the ones a first-run user actually needs.
                profileCard.staggeredAppear(index: 0)
                unitsCard.staggeredAppear(index: 1)
                appearanceCard.staggeredAppear(index: 2)
                strapCard.staggeredAppear(index: 3)
                streakCard.staggeredAppear(index: 4)
                featuresCard.staggeredAppear(index: 5)

                // Lower-frequency sections collapse behind a single default-closed disclosure so the
                // screen opens at ~6 sections instead of 11. Nothing is removed; every section here
                // (Recovery / advanced scoring, display + session options, and Backup & restore)
                // stays one tap away.
                SettingsDisclosureGroup(
                    title: "Advanced",
                    subtitle: "Recovery, HRV tuning, display options, and backup. Tucked away to keep the everyday screen tidy.",
                    isExpanded: $advancedOpen
                ) {
                    recoveryCard
                    hrvCard   // #518: Continuous HRV capture + HRV window moved here out of the always-visible Strap card
                    advancedCards
                    backupCard
                }
                .staggeredAppear(index: 6)

                // About stays expanded at the foot (version, links and the help sheets people return to).
                aboutCard.staggeredAppear(index: 7)
            }
        }
        .alert(data.alertTitle, isPresented: $data.showAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(data.alertMessage)
        }
        // Title and buttons reuse catalogue strings that already carry all nine locales, rather than
        // minting new copy that would ship English everywhere until someone translated it. The message
        // below is where the specifics live. (#1807)
        .alert("Backup problem", isPresented: $data.showOversizeConfirm) {
            Button("Restore") { data.runImport(allowOversize: true) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(data.oversizeMessage)
        }
        .confirmationDialog("Recalibrate your Charge baseline?",
                            isPresented: $showRecalibrateConfirm, titleVisibility: .visible) {
            Button("Recalibrate") { data.recalibrateCharge(model: model) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This restarts the roughly 4-night build-up for Charge and your HRV baseline. Your history stays. Use it if a bad first week, like wearing it while sick, set your baseline off.")
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewView(onClose: { showWhatsNew = false })
        }
        .sheet(isPresented: $showScoringGuide) {
            ScoringGuideView(onClose: { showScoringGuide = false })
        }
        .sheet(isPresented: $showHowMovaWorks) {
            HowMovaWorksView(onClose: { showHowMovaWorks = false })
        }
        .sheet(isPresented: $showAppleWatchSetup) {
            AppleWatchSetupView(onClose: { showAppleWatchSetup = false })
        }
        .sheet(isPresented: $showStepsCalibration) {
            StepsCalibrationSheet(repo: model.repo, onClose: { showStepsCalibration = false })
                .environmentObject(profile)
        }
        .sheet(isPresented: $showHostedSync) {
            HostedSyncView(repo: model.repo, onClose: { showHostedSync = false })
        }
    }

    // MARK: - Profile & account

    /// The unified "You" section (docs/proposals/unified-profile-sync.md §1.2): one
    /// card hosting the account header (when signed in) above the same body-metric
    /// rows that used to stand alone as "Profile", plus the single entry point into
    /// the account & sync sheet. Signed-out users get the identical rows minus the
    /// account chrome — profile editing never requires sign-in.
    private var profileCard: some View {
        SettingsSection(
            icon: "person.fill",
            title: "Profile & account",
            blurb: "These power your heart-rate zones, calorie estimates and recovery baselines. Keep them accurate."
        ) {
            VStack(spacing: 0) {
                profileAccountHeader
                profilePhotoRow
                rowDivider
                FormRow(label: "Date of birth") {
                    HStack(spacing: 12) {
                        Text("\(profile.age)")
                            .font(StrandFont.bodyNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .frame(minWidth: 28, alignment: .trailing)
                        // #146: age is derived from the date of birth, so it advances on its own.
                        DatePicker("Date of birth",
                                   selection: $profile.dateOfBirth,
                                   in: ProfileStore.dateOfBirthRange,
                                   displayedComponents: .date)
                            .labelsHidden()
                            .tint(StrandPalette.accent)
                            .accessibilityLabel("Date of birth, age \(profile.age) years")
                    }
                }
                rowDivider
                FormRow(label: "Sex") {
                    Picker("Sex", selection: $profile.sex) {
                        Text("Male").tag("male")
                        Text("Female").tag("female")
                        Text("Non-binary").tag("nonbinary")
                    }
                    .labelsHidden()
                    // #43: .menu, not .segmented + .fixedSize(). In FormRow's label(∞)+control HStack a
                    // segmented picker collapses WITHOUT .fixedSize() but OVERFLOWS the screen WITH it once
                    // the labels are long (German "Nicht-binär") or Text Size is enlarged — the oversized
                    // Settings screen users reported. A menu is a compact button that fits any label length.
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Sex")
                }
                rowDivider
                FormRow(label: "Weight") {
                    // Imperial mode steps in pounds and stores the kg equivalent; metric steps in kg.
                    if unitSystem == .imperial {
                        poundsField(weightKg: $profile.weightKg)
                    } else {
                        measureField(value: $profile.weightKg, unit: "kg",
                                     range: 30...250, step: 0.5, format: "%.1f",
                                     accessibility: String(localized: "Weight in kilograms"))
                    }
                }
                rowDivider
                FormRow(label: "Height") {
                    // Imperial mode steps in whole inches and stores the cm equivalent; metric steps in cm.
                    if unitSystem == .imperial {
                        feetInchesField(heightCm: $profile.heightCm)
                    } else {
                        measureField(value: $profile.heightCm, unit: "cm",
                                     range: 120...230, step: 1, format: "%.0f",
                                     accessibility: String(localized: "Height in centimetres"))
                    }
                }
                rowDivider
                // Waist (optional). Unlike the rows above it, an empty waist is valid (0 = unset).
                // VO₂max is ALWAYS offered (the Uth HR-ratio fallback needs no waist, #1391); a waist just
                // upgrades it to the more accurate Nes waist-based estimate. It does NOT sharpen the Fitness
                // Age itself (the body term cancels in the Nes model), so the note says it makes VO₂max more
                // accurate rather than implying it tunes the age.
                FormRow(label: "Waist (optional)") {
                    // Imperial mode steps in whole inches and stores the cm equivalent; metric steps in cm.
                    if unitSystem == .imperial {
                        waistInchesField(waistCm: $profile.waistCm)
                    } else {
                        waistCentimetresField(waistCm: $profile.waistCm)
                    }
                }
                Text("Optional: VO₂max builds from about 4 nights of heart rate; a waist makes it more accurate. The Fitness Age itself doesn't need it. Measure around your middle, at the navel.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                rowDivider
                FormRow(label: "Max heart rate") {
                    VStack(alignment: .trailing, spacing: 6) {
                        hrMaxField
                        Text(profile.hrMaxOverride > 0
                             ? "Manual override"
                             : "Auto · \(profile.hrMax) bpm (Tanaka)")
                            .font(StrandFont.footnote)
                            .foregroundStyle(profile.hrMaxOverride > 0
                                             ? StrandPalette.accent
                                             : StrandPalette.textTertiary)
                    }
                }
                rowDivider
                // Custom HR zones (#531, ): replace the conventional %HRmax bands with five
                // personalized inclusive BPM lower bounds. Off = the effective set stays conventional.
                FormRow(label: "Custom HR zones") {
                    Toggle("Custom HR zones", isOn: Binding(
                        get: { profile.hasCustomHRZones },
                        set: { profile.setCustomHRZonesEnabled($0) }
                    ))
                    .labelsHidden()
                    .accessibilityLabel("Custom HR zones")
                }
                if profile.hasCustomHRZones {
                    Text("Set the BPM where each zone begins. Turn off to restore the default percentage-of-max zones.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(profile.hrZoneThresholds.indices, id: \.self) { index in
                        rowDivider
                        FormRow(label: "Zone \(index + 1) starts") {
                            hrZoneThresholdField(index: index)
                        }
                    }
                }
                rowDivider
                FormRow(label: "Day cycle") {
                    Picker("Day starts", selection: Binding(
                        get: { DayCycleMode.persisted(dayCycleModeRaw) },
                        set: { mode in
                            profile.setDayCycleMode(mode)
                            Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
                        }
                    )) {
                        Text("Main sleep").tag(DayCycleMode.sleepOnset)
                        Text("00:00").tag(DayCycleMode.midnight)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                Text(dayCycleModeRaw == DayCycleMode.midnight.rawValue
                     ? "Uses a conventional local calendar day from 00:00 to 00:00."
                     : "Default. Steps and in-progress Effort restart at the beginning of detected main sleep. Naps do not start a new day; missing sleep falls back to local midnight.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                rowDivider
                // Step calibration (#139/#132): daily steps = @57 counter ticks ÷ this divisor.
                // 1.0 = raw pass-through until the true 5/MG tick rate is known. The divisor goes
                // up to 30 because a 5/MG motion counter can overcount by ~24×; the stepper uses a
                // variable increment (fine near 1.0, coarse up top) so high values stay reachable.
                FormRow(label: "Step calibration") {
                    HStack(spacing: 10) {
                        Text(String(format: "%.1f", profile.stepTicksPerStep))
                            .font(StrandFont.bodyNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .frame(minWidth: 44, alignment: .trailing)
                        Stepper("Step calibration") {
                            profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: true)
                            profile.stepTicksPerStepManual = true
                        } onDecrement: {
                            profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: false)
                            profile.stepTicksPerStepManual = true
                        }
                            .labelsHidden()
                            .accessibilityLabel("Step calibration, \(String(format: "%.1f", profile.stepTicksPerStep)) counter ticks per step")
                    }
                }
                Text("Counter ticks per step. Leave at 1.0 unless your steps run high. On a WHOOP 5/MG they can run very high (10× or more), so this goes up to 30. Walk a known 1,000 steps and divide MOVA's count by the real count to get your value.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(stepScaleSummary)
                    .font(StrandFont.footnote)
                    .foregroundStyle(profile.stepTicksPerStepManual
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                rowDivider
                // Tap-through to the WHOOP 4.0 steps-ESTIMATE calibration (a SEPARATE thing from the
                // 5/MG @57 counter divisor above): a 4.0 sends no step count, so MOVA estimates steps
                // from motion and calibrates that to the phone. The sheet explains it, shows the fit +
                // a recent estimated-vs-phone comparison, and offers a manual coefficient.
                Button {
                    showStepsCalibration = true
                } label: {
                    FormRow(label: "Steps estimate") {
                        HStack(spacing: 8) {
                            Text(stepsCalibrationSummary)
                                .font(StrandFont.footnote)
                                .foregroundStyle(profile.stepsManualCoefficient > 0
                                                 ? StrandPalette.accent : StrandPalette.textTertiary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("Steps estimate calibration. \(stepsCalibrationSummary). Opens the calibration screen.")
                Text("For a WHOOP 4.0, which sends no step count: MOVA estimates steps from motion, calibrated to your phone. Tap to see how close it is and adjust it.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                rowDivider
                // The sheet owns the whole account surface (sign-in/out, verification,
                // device + sync cards) — this card only hosts the entry point.
                MovaButton(SyncAuthManager().isConfigured
                           ? "Open account & sync"
                           : "Optional: sign in to sync",
                           systemImage: "arrow.right.circle",
                           kind: .secondary, fullWidth: true) {
                    showHostedSync = true
                }
                .padding(.vertical, MovaMetrics.space2)
            }
        }
    }

    /// The account header row inside the merged card — only when signed in. Reads
    /// `SyncAuthManager` live so closing the account sheet (which re-renders via
    /// `showHostedSync`) reflects a fresh sign-in or sign-out without wiring.
    @ViewBuilder private var profileAccountHeader: some View {
        let auth = SyncAuthManager()
        if auth.isConfigured {
            FormRow(label: "Account") {
                VStack(alignment: .trailing, spacing: 4) {
                    ProviderChip(providers: auth.providers)
                    if let email = auth.userEmail, !email.isEmpty {
                        Text(email)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
            rowDivider
        }
    }

    /// Compact profile-photo control kept inside the Profile card so the optional avatar does not
    /// consume a second top-level settings section. PhotosUI works on both supported platforms.
    private var profilePhotoRow: some View {
        let hasAvatar = profile.hasAvatar
        return VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(spacing: MovaMetrics.space3) {
                ProfileAvatarView(
                    imageData: profile.avatarImageData,
                    size: MovaMetrics.profileAvatarDiameter
                )
                    .accessibilityLabel(hasAvatar ? "Your profile photo" : "No profile photo set")

                PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                    Text(hasAvatar ? "Change photo" : "Choose photo")
                }
                .buttonStyle(MovaButtonStyle(.secondary, fullWidth: true))

                if hasAvatar {
                    Button {
                        profile.clearAvatar()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(MovaButtonStyle(.tertiary))
                    .accessibilityLabel("Remove photo")
                    .accessibilityHint("Reverts to the default profile icon")
                }
            }

            Text("Optional. Add a photo for your avatar. It stays on \(Platform.deviceNounPhrase) and is never uploaded.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Load the picked photo's bytes, then hand them to the store (which downscales + persists).
        // Clearing the selection afterwards lets the user re-pick the same photo if they want.
        .onChange(of: avatarPickerItem) { newItem in
            guard let newItem else { return }
            Task {
                let data = try? await newItem.loadTransferable(type: Data.self)
                await MainActor.run {
                    if let data { profile.setAvatar(data) }
                    avatarPickerItem = nil
                }
            }
        }
    }

    /// One recent-background preset: a small cropped thumbnail (accent-ringed when active) over its
    /// fill-mode label. Tapping re-applies that image + scaling.
    @ViewBuilder
    private func backgroundRecentThumb(thumb: Image?, mode: BackgroundFillMode, active: Bool,
                                       action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if let thumb { thumb.resizable().scaledToFill() } else { StrandPalette.surfaceInset }
                }
                .frame(width: 64, height: 64)
                .clipShape(shape)
                .overlay(shape.strokeBorder(active ? StrandPalette.accent : StrandPalette.hairline,
                                            lineWidth: active ? 2 : 1))
                Text(mode.label)
                    .font(StrandFont.caption)
                    .foregroundStyle(active ? StrandPalette.accent : StrandPalette.textTertiary)
            }
        }
        .buttonStyle(.plain)
    }

    /// Custom background image controls (#custom-background): pick from Photos or Browse the files,
    /// choose the fill mode, and (once set) enable / remove. The store downscales + persists a
    /// device-local file — nothing here is uploaded (MOVA is offline), and it is left out of `.movabak`.
    /// Wrapped in a layout-transparent `Group` so the picker `onChange` + the file importer can hang off
    /// the whole cluster while it still flows inside the appearance VStack.
    @ViewBuilder
    private var backgroundImageControls: some View {
        let hasImage = backgroundStore.hasImage
        Group {
            HStack(spacing: MovaMetrics.space2) {
                PhotosPicker(selection: $backgroundPickerItem, matching: .images) {
                    Text(hasImage ? "Replace from Photos" : "Choose from Photos")
                }
                .buttonStyle(MovaButtonStyle(.secondary, fullWidth: true))

                Button {
                    showBackgroundFileImporter = true
                } label: {
                    Text("Browse files")
                }
                .buttonStyle(MovaButtonStyle(.secondary, fullWidth: true))
            }

            if hasImage {
                // Recent presets: tap a thumbnail to re-apply that image + the scaling it was last shown
                // with. The first (accent-ringed) one is the active background.
                if !backgroundStore.recents.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Recent")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                        HStack(spacing: 10) {
                            ForEach(backgroundStore.recents.indices, id: \.self) { index in
                                backgroundRecentThumb(
                                    thumb: backgroundStore.thumbnails.indices.contains(index)
                                        ? backgroundStore.thumbnails[index] : nil,
                                    mode: backgroundStore.recents[index].fillMode,
                                    active: index == 0,
                                    action: { backgroundStore.applyRecent(index) })
                            }
                        }
                    }
                }

                Toggle(isOn: $backgroundStore.enabled) {
                    Text("Show custom background")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)

                FormRow(label: "Scaling") {
                    Picker("Scaling", selection: Binding(
                        get: { backgroundStore.fillMode },
                        set: { backgroundStore.setFillMode($0) })) {
                        ForEach(BackgroundFillMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Background scaling")
                }

                Button {
                    backgroundStore.clearImage()
                } label: {
                    Text("Remove image")
                }
                .buttonStyle(MovaButtonStyle(.tertiary))
                .accessibilityHint("Removes the custom background and restores the day-cycle sky")
            }

            Text("Optional. Use your own photo behind every tab, in place of the day-cycle sky. It stays on \(Platform.deviceNounPhrase) and is never uploaded. Pair it with Transparent cards above to let it show through.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Load the picked photo's bytes, hand them to the store (which downscales + persists), then clear
        // the selection so the same photo can be re-picked. Mirrors the avatar row.
        .onChange(of: backgroundPickerItem) { newItem in
            guard let newItem else { return }
            Task {
                let data = try? await newItem.loadTransferable(type: Data.self)
                await MainActor.run {
                    if let data { backgroundStore.setImage(from: data) }
                    backgroundPickerItem = nil
                }
            }
        }
        // "Browse files" — the system file browser. The picked URL is security-scoped (outside the
        // sandbox), so bracket the one-time read; we copy the bytes into our own file immediately.
        .fileImporter(isPresented: $showBackgroundFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { backgroundStore.setImage(from: data) }
        }
    }

    /// One-line state for the @57 ticks-per-step divisor, shown under its caption: a hand-set value is
    /// marked manual (the engine keeps it), an auto-fitted value names how many phone-counted days fed
    /// the fit, and an unfitted value counts the overlap days collected toward MIN_CALIBRATION_DAYS.
    private var stepScaleSummary: String {
        if profile.stepTicksPerStepManual { return String(localized: "Manual") }
        if profile.stepTicksPerStepSampleDays >= StepsEstimateEngine.minCalibrationDays {
            return String(localized: "Auto · \(profile.stepTicksPerStepSampleDays) days")
        }
        return String(localized: "Calibrating (\(profile.stepTicksPerStepSampleDays) of \(StepsEstimateEngine.minCalibrationDays))")
    }

    /// One-line state for the "Steps estimate" tap-through row: manual, the auto-fit confidence, or a
    /// not-yet-calibrated prompt — so the row reflects the current calibration without opening the sheet.
    private var stepsCalibrationSummary: String {
        if profile.stepsManualCoefficient > 0 { return String(localized: "Manual") }
        if profile.stepsCalibrationCoefficient > 0 {
            return String(localized: "Auto · \(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) confidence")
        }
        return String(localized: "Not calibrated")
    }

    /// Numeric weight/height field: tabular value + small +/- stepper.
    private func measureField(value: Binding<Double>, unit: String,
                              range: ClosedRange<Double>, step: Double,
                              format: String, accessibility: String) -> some View {
        HStack(spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space1) {
                Text(String(format: format, value.wrappedValue))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: MovaMetrics.formValueColumnWidth, alignment: .center)
                Text(unit)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            Stepper(accessibility, value: value, in: range, step: step)
                .labelsHidden()
                .accessibilityLabel(accessibility)
        }
        .fixedSize()
    }

    /// Imperial weight entry: shows pounds, steps in 1-lb increments, and writes the kg equivalent back
    /// to the SI-stored profile. Range mirrors the metric 30…250 kg (≈66…551 lb).
    private func poundsField(weightKg: Binding<Double>) -> some View {
        let lb = Binding<Double>(
            get: { UnitFormatter.kgToPounds(weightKg.wrappedValue) },
            set: { weightKg.wrappedValue = $0 / UnitFormatter.poundsPerKilogram }
        )
        return HStack(spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space1) {
                Text(String(format: "%.0f", lb.wrappedValue))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: MovaMetrics.formValueColumnWidth, alignment: .center)
                Text("lb")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            Stepper("Weight in pounds", value: lb, in: 66...551, step: 1)
                .labelsHidden()
                .accessibilityLabel("Weight, \(Int(lb.wrappedValue.rounded())) pounds")
        }
        .fixedSize()
    }

    /// Imperial height entry: shows feet′ inches″, steps in whole inches, and writes the cm equivalent
    /// back to the SI-stored profile. Range mirrors the metric 120…230 cm (≈47…91 in).
    private func feetInchesField(heightCm: Binding<Double>) -> some View {
        let inches = Binding<Double>(
            get: { UnitFormatter.cmToInches(heightCm.wrappedValue).rounded() },
            set: { heightCm.wrappedValue = $0 * UnitFormatter.centimetersPerInch }
        )
        let parts = UnitFormatter.cmToFeetInches(heightCm.wrappedValue)
        return HStack(spacing: MovaMetrics.space2) {
            Text("\(parts.feet)′ \(parts.inches)″")
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: MovaMetrics.formWideValueColumnWidth, alignment: .center)
            Stepper("Height in inches", value: inches, in: 47...91, step: 1)
                .labelsHidden()
                .accessibilityLabel("Height, \(parts.feet) feet \(parts.inches) inches")
        }
        .fixedSize()
    }

    /// Metric waist entry: 0 = unset (shows a muted "Not set" rather than a misleading 0 cm). Steps in
    /// 1-cm increments; the first increment from unset lands at a sensible 80 cm so the stepper doesn't
    /// crawl up from the range floor. Mirrors `measureField` but tolerant of the optional empty state.
    private func waistCentimetresField(waistCm: Binding<Double>) -> some View {
        let set = waistCm.wrappedValue > 0
        return HStack(spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space1) {
                Text(set ? String(format: "%.0f", waistCm.wrappedValue) : String(localized: "Not set"))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(set ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    .frame(minWidth: MovaMetrics.formValueColumnWidth, alignment: .center)
                if set {
                    Text("cm")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize()
                }
            }
            .fixedSize()
            Stepper("Waist in centimetres") {
                waistCm.wrappedValue = min(160, (set ? waistCm.wrappedValue : 79) + 1)
            } onDecrement: {
                // Stepping below the 60-cm floor clears it back to unset (optional).
                let next = waistCm.wrappedValue - 1
                waistCm.wrappedValue = next < 60 ? 0 : next
            }
                .labelsHidden()
                .accessibilityLabel(set ? "Waist, \(Int(waistCm.wrappedValue.rounded())) centimetres" : "Waist not set")
        }
        .fixedSize()
    }

    /// Imperial waist entry: 0 = unset (muted "Not set"); otherwise shows whole inches and stores the cm
    /// equivalent — the same metric/imperial treatment as Height. First increment from unset lands near a
    /// sensible 31″. Range mirrors the metric 60…160 cm (≈24…63 in).
    private func waistInchesField(waistCm: Binding<Double>) -> some View {
        let set = waistCm.wrappedValue > 0
        let inches = set ? UnitFormatter.cmToInches(waistCm.wrappedValue).rounded() : 0
        return HStack(spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space1) {
                Text(set ? "\(Int(inches))" : "Not set")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(set ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    .frame(minWidth: MovaMetrics.formValueColumnWidth, alignment: .center)
                if set {
                    Text("in")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize()
                }
            }
            .fixedSize()
            Stepper("Waist in inches") {
                let nextIn = (set ? inches : 30) + 1
                waistCm.wrappedValue = min(160, nextIn * UnitFormatter.centimetersPerInch)
            } onDecrement: {
                let nextIn = inches - 1
                // Stepping below the ~24″ floor clears it back to unset (optional).
                waistCm.wrappedValue = nextIn < 24 ? 0 : nextIn * UnitFormatter.centimetersPerInch
            }
                .labelsHidden()
                .accessibilityLabel(set ? "Waist, \(Int(inches)) inches" : "Waist not set")
        }
        .fixedSize()
    }

    /// HR-max override: 0 = auto. Shown as a compact tabular value with a stepper.
    private var hrMaxField: some View {
        HStack(spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space1) {
                Text(profile.hrMaxOverride > 0 ? "\(profile.hrMaxOverride)" : "Auto")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(profile.hrMaxOverride > 0
                                     ? StrandPalette.textPrimary
                                     : StrandPalette.textTertiary)
                    .frame(width: MovaMetrics.formValueColumnWidth, alignment: .center)
                Text("bpm")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            Stepper("Max heart rate override",
                    value: $profile.hrMaxOverride, in: 0...230, step: 1)
                .labelsHidden()
                .accessibilityLabel("Max heart rate override, \(profile.hrMaxOverride == 0 ? "automatic" : "\(profile.hrMaxOverride) bpm")")
        }
        .fixedSize()
    }

    /// One personalized zone lower bound (bpm), stepped neighbour-aware (see `Profile.stepHRZoneThreshold`)
    /// so the five bounds stay strictly increasing. Mirrors `hrMaxField`'s compact value + stepper layout.
    private func hrZoneThresholdField(index: Int) -> some View {
        let value = profile.hrZoneThresholds.indices.contains(index) ? profile.hrZoneThresholds[index] : 0
        return HStack(spacing: MovaMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space1) {
                Text("\(value)")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: MovaMetrics.formValueColumnWidth, alignment: .center)
                Text("bpm")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize()
            }
            .fixedSize()
            Stepper("",
                    onIncrement: { profile.stepHRZoneThreshold(at: index, up: true) },
                    onDecrement: { profile.stepHRZoneThreshold(at: index, up: false) })
                .labelsHidden()
                .accessibilityLabel("Zone \(index + 1) starts at \(value) beats per minute")
        }
        .fixedSize()
    }

    // MARK: - Units

    /// Independent body and exercise-distance unit choices plus temperature and Effort overrides.
    /// Display-only — nothing stored changes; MOVA keeps everything in SI.
    private var unitsCard: some View {
        SettingsSection(
            icon: "ruler",
            title: "Units",
            blurb: "Choose body measurements and exercise distance separately. Your data is always stored the same way; these settings only change its display."
        ) {
            VStack(spacing: 0) {
                FormRow(label: "Body measurements") {
                    Picker("Body measurements", selection: $unitSystemRaw) {
                        Text("Metric").tag(UnitSystem.metric.rawValue)
                        Text("Imperial").tag(UnitSystem.imperial.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Body measurement units")
                }
                rowDivider
                FormRow(label: "Exercise distance & pace") {
                    Picker("Exercise distance & pace", selection: distanceSystemBinding) {
                        Text("Kilometres").tag(UnitSystem.metric.rawValue)
                        Text("Miles").tag(UnitSystem.imperial.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Exercise distance and pace units")
                }
                rowDivider
                FormRow(label: "Temperature") {
                    // Three-way: "Follow body" follows body measurements; °C / °F pin it explicitly.
                    Picker("Temperature", selection: $temperatureRaw) {
                        Text("Follow body").tag("")
                        Text("°C").tag(TemperatureUnit.celsius.rawValue)
                        Text("°F").tag(TemperatureUnit.fahrenheit.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Temperature unit")
                }
                rowDivider
                FormRow(label: "Skin temperature") {
                    // #1846: lead with a temperature ("33.5 °C") or with the move from your own baseline
                    // ("-0.1 Δ°C"). Only a PREFERENCE — a night that measured just one of the two still
                    // shows that one, so the choice can never blank a card.
                    Picker("Skin temperature", selection: $skinTempDisplayRaw) {
                        Text("Temperature").tag("")
                        Text("vs baseline").tag(SkinTempDisplay.Kind.deviation.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Skin temperature display")
                }
                rowDivider
                // Effort scale (#268) — show MOVA's native 0–100 Effort or WHOOP's 0–21 Day Strain axis.
                // Display-only; the stored value never changes, so a flip just re-labels every Effort read-out.
                FormRow(label: "Effort scale") {
                    Picker("Effort scale", selection: $effortScaleRaw) {
                        Text("0-100").tag(EffortScale.hundred.rawValue)
                        Text("0-21").tag(EffortScale.whoop.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Effort scale")
                }

                // #1545: directly under the Effort SCALE row on purpose. It shipped in the advanced
                // block beside the SpO2 and stress-baseline toggles, where the person who asked for it
                // could not find it. The two are different concepts — that row is the display AXIS,
                // this the computation RECIPE — but a user asking "how is my Effort worked out" reaches
                // for the same place for both, and each row's caption separates them.
                // MARK: #1545 Effort scale — Banister exponential TRIMP instead of Edwards zones.
                Divider().overlay(StrandPalette.hairline)

                Toggle(isOn: $banisterEffortEnabled) {
                    Text("Effort: exponential intensity scale")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .onChangeCompat(of: banisterEffortEnabled) { _ in
                    // Re-score immediately on the flip. The recipe changes stored Effort for EVERY day in
                    // the window, so without this the user waits up to 30 min for the next analyze loop
                    // while the screen still shows scores from the recipe they just turned off — and the
                    // toggle's own copy promises the history is re-scored. Same pattern as the SpO2
                    // candidate and HRV-window toggles (analyzeRecent → refresh).
                    Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
                }
                Text("Scores Effort on an exponential intensity curve (Banister TRIMP) instead of the default heart-rate zones (Edwards). The default earns nothing below half of your heart-rate reserve, so an hour of lifting — where hard sets average out against the rests — can score close to zero. The exponential curve has no floor and weights short, hard efforts far more heavily. Re-scores your history, and both scales reach the same maximum. Off by default.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Appearance (Theme everywhere; alternate app icon iOS-only)

    /// Theme (System / Light / Dark) on every platform, plus the iOS app-icon choice. The Theme picker
    /// writes `AppearanceMode.storageKey`, which both app roots read via `.preferredColorScheme`; because
    /// every palette token is a dynamic `Color(light:dark:)`, the whole UI re-resolves on change.
    /// Day streak (#569): consecutive days with a Charge score, computed on-device from the merged
    /// daily metrics. A day qualifies when its `DailyMetric` has a `recovery` value. The math is the
    /// pure `StreakCalculator` (Swift/Kotlin twin).
    private var streakCard: some View {
        let days = model.repo.days
        let today = AnalyticsEngine.dayString(Int(Date().timeIntervalSince1970),
                                              offsetSec: TimeZone.current.secondsFromGMT())
        let s = StreakCalculator.streaks(dayKeys: days.map { $0.day },
                                         qualified: days.map { $0.recovery != nil },
                                         today: today)
        return MovaCard(tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Streak").strandOverline()
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(s.current)")
                        .font(StrandFont.number(30))
                        .foregroundStyle(StrandPalette.accent)
                    Text(s.current == 1 ? "day in a row" : "days in a row")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Text(s.longest == 1 ? "Longest: 1 day" : "Longest: \(s.longest) days")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }

    /// Bridges the SwiftUI `ColorPicker` (a `Color`) to the persisted custom-accent hex string.
    private var customAccentBinding: Binding<Color> {
        Binding(
            get: { Color(hex: accentCustomHex) },
            set: { accentCustomHex = $0.movaAccentHex ?? AccentColor.defaultCustomHex }
        )
    }

    /// The Theme PRESET is derived from the four coordinated prefs (no stored value): reads which preset
    /// the live combination matches (or `.custom`), and on pick writes accent + chart + backdrop + opacity.
    private var themePresetBinding: Binding<ThemePreset> {
        Binding(
            get: {
                ThemePreset.matching(
                    accent: AccentColor.resolve(accentRaw),
                    chart: ChartStyle.resolve(chartStyleRaw),
                    backdrop: showDayCycleBackground,
                    cardOpacity: cardOpacityPercent)
            },
            set: { preset in
                guard let r = preset.recipe else { return }   // .custom → no-op
                accentRaw = r.accent.rawValue
                chartStyleRaw = r.chart.rawValue
                showDayCycleBackground = r.backdrop
                cardOpacityPercent = r.cardOpacity
            }
        )
    }

    private var appearanceCard: some View {
        SettingsSection(
            icon: "circle.lefthalf.filled",
            title: "Appearance",
            blurb: "Choose Light, Dark, or follow your system. Dark is the signature near-black; Light keeps the same clean look on a bright canvas."
        ) {
            VStack(spacing: 0) {
                // App-owned copy language. Apple binds a bundle localization at process launch, so this
                // takes effect after the user reopens MOVA (the note below says so). Sits above the theme
                // controls because it re-words everything under it.
                FormRow(label: "Language") {
                    Picker("Language", selection: $appLanguageRaw) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language == .system ? String(localized: "System default") : language.autonym)
                                .tag(language.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Language")
                    .onChangeCompat(of: appLanguageRaw) { AppLanguage.apply($0) }
                }
                Text("Language changes take effect after you reopen MOVA.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, MovaMetrics.space1)
                rowDivider
                // #1821: sits with Language rather than in Units because it is an app-owned display
                // CONVENTION, not a unit of measurement — and like Language it offers "System default",
                // which here means the device's own 24-Hour Time switch rather than the region default.
                // Unlike Language this needs no relaunch: the formatter caches per resolved template.
                FormRow(label: "Clock") {
                    Picker("Clock", selection: $clockFormatRaw) {
                        Text("System default").tag(ClockFormatPreference.system.rawValue)
                        Text("12-hour").tag(ClockFormatPreference.twelveHour.rawValue)
                        Text("24-hour").tag(ClockFormatPreference.twentyFourHour.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Clock")
                    // #1829: the resolved clock is memoised, so the write has to drop the memo or the
                    // picker would appear to do nothing until the app restarted.
                    .onChangeCompat(of: clockFormatRaw) { _ in AppClock.invalidate() }
                }
                rowDivider
                #if os(iOS)
                // iPhone-only: the interface itself. Neo is the character-led redesign; Classic is the
                // shared-screen look the Mac also runs. Flipping it re-reads `NeoDesign.enabled` at the
                // next body pass — every iOS branch of a shared screen is gated on that read.
                FormRow(label: "App design") {
                    Picker("App design", selection: $neoDesign) {
                        Text("Neo").tag(true)
                        Text("Classic").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("App design")
                }
                rowDivider
                #endif
                // The Coach master switch. Offered on BOTH platforms, not only where the bottom bar is: it
                // does not hide chrome, it turns the AI off, and macOS reaches the same Coach from its
                // sidebar. With this off the tab (or sidebar row) goes, the Today launcher card goes, and
                // the daily brief is cancelled -- the brief being the surface that would otherwise keep
                // calling a provider from the background with no UI to reveal it. The saved provider key is
                // kept, so this is a flip rather than a re-setup.
                FormRow(label: "AI Coach") {
                    Toggle("", isOn: $coachEnabled)
                        .labelsHidden()
                        .tint(StrandPalette.accent)
                        .accessibilityLabel("AI Coach")
                }
                .onChangeCompat(of: coachEnabled) { on in
                    // Switching the AI off has to TAKE DOWN what the brief already published, not just stop the
                    // next one: the widget renders the last brief it was given, so without this a wearer would
                    // still be looking at AI output on their home screen after turning the AI off.
                    CoachBriefScheduler.applyMasterSwitch(on)
                }
                rowDivider
                // Theme presets — one-tap bundles coordinating accent + chart world + backdrop + card
                // opacity. Derived (no stored value): tweaking any control below flips this to Custom.
                FormRow(label: "Preset") {
                    Picker("Preset", selection: themePresetBinding) {
                        ForEach(ThemePreset.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Theme preset")
                }
                rowDivider
                FormRow(label: "Theme") {
                    Picker("Theme", selection: $appearanceRaw) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Theme")
                }
                rowDivider   // #79: the segmented rows sat flush against each other (missing separator)
                FormRow(label: "Chart colours") {
                    // Default = MOVA's clean metric ramps; Classic = the throwback red→amber→green
                    // readiness scale (cool→hot zones, green→red stress). Both schemes.
                    Picker("Chart colours", selection: $chartStyleRaw) {
                        ForEach(ChartStyle.allCases) { style in
                            Text(style.label).tag(style.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Chart colours")
                }
                rowDivider
                FormRow(label: "Sleep chart") {
                    // Classic = the per-stage timeline rows (default). Filled/Ribbon = the WHOOP-style
                    // single stepped hypnogram, filled to the baseline or as a slim band. Display-only —
                    // same stages either way; falls back to Classic on a night with no timestamped segments.
                    Picker("Sleep chart", selection: $sleepChartStyleRaw) {
                        ForEach(SleepChartStyle.allCases) { style in
                            Text(style.label).tag(style.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Sleep chart")
                }
                rowDivider
                // Chrome accent colour — the links/buttons/selection tint only. The recovery/strain/sleep
                // DATA colours follow "Chart colours" above, never this. Custom reveals a colour well.
                FormRow(label: "Accent") {
                    Picker("Accent", selection: $accentRaw) {
                        ForEach(AccentColor.allCases) { c in
                            Text(c.label).tag(c.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Accent colour")
                }
                if AccentColor.resolve(accentRaw) == .custom {
                    rowDivider
                    FormRow(label: "Custom colour") {
                        ColorPicker("Custom colour", selection: customAccentBinding, supportsOpacity: false)
                            .labelsHidden()
                            .accessibilityLabel("Custom accent colour")
                    }
                }
                rowDivider
                // Trend chart style (line vs bar). Display-only: flips the Trends tab's charts between the
                // gradient line + area and value-ramp bars. The plotted data is identical either way.
                FormRow(label: "Trend charts") {
                    Picker("Trend charts", selection: $trendChartStyleRaw) {
                        ForEach(TrendChartStyle.allCases) { style in
                            Text(style.label).tag(style.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Trend chart style")
                }

                rowDivider
                // MARK: Reduce motion in MOVA — pose every looping animation still and stop the tilt
                // sensor, WITHOUT requiring system Low Power Mode. Off by default; system Reduce Motion
                // and Low Power Mode already force the same behaviour, this is the third, in-app signal.
                Toggle(isOn: $quietMotion) {
                    Text("Reduce motion in MOVA")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Holds the liquid gauges, the sky and the tilt response still, and turns off the motion sensor that drives them. Saves battery. Low Power Mode and the system Reduce Motion setting already do this.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                rowDivider
                // MARK: Living score rings — the breathing, glowing Charge/Effort/Rest rings everywhere a
                // score ring shows. On by default; off draws the still gauges.
                Toggle(isOn: $livingRings) {
                    Text("Living score rings")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Draws the Charge, Effort and Rest score rings as softly breathing, glowing rings. Turn it off for the still rings.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if livingRings {
                    Toggle(isOn: $reactsToMovement) {
                        Text("React to device movement")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .toggleStyle(.switch)
                    .tint(StrandPalette.accent)
                    Text("Lets the living rings lean and shimmer as you tilt the phone. The rings still breathe on their own with this off; it only stops reading the motion sensor.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                rowDivider
                // MARK: Day-cycle background — the time-of-day scene behind Today (#698). On by default.
                // Off swaps it for the plain dark canvas for people who find the moving scene distracting.
                Toggle(isOn: $showDayCycleBackground) {
                    Text("Day-cycle background")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Shows a soft sunrise, day, dusk and night scene behind the Today screen. Turn it off for a plain dark canvas. Your cards stay exactly as readable.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // MARK: Sky behind cards — extend the day-cycle sky behind the WHOLE Today scroll so the
                // Card-transparency slider reveals it under every card (not just the hero). Opt-in, off by
                // default; pairs with Card transparency below.
                Toggle(isOn: $skyBehindCards) {
                    Text("Sky behind cards")
                        .font(StrandFont.subhead)
                        // Greyed when day-cycle is off — the sky it extends isn't drawn then (Android parity).
                        .foregroundStyle(showDayCycleBackground ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .disabled(!showDayCycleBackground)
                Text("Extends the sky behind the whole Today screen, so lowering Card transparency lets it show through every card. Needs the day-cycle background on.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // MARK: Transparent cards — a quick on/off over the SAME cardOpacityPercent (no separate
                // pref), so it stays in lock-step with the slider below. Off = solid (100%); on = a sensible
                // see-through default the slider then fine-tunes. Lets the custom background (or the sky)
                // show through the cards. `isOn` is derived from the opacity, so dragging to solid flips off.
                Toggle(isOn: Binding(
                    get: { cardOpacityPercent < 100 },
                    set: { on in cardOpacityPercent = on ? (cardOpacityPercent >= 100 ? 70 : cardOpacityPercent) : 100 }
                )) {
                    Text("Transparent cards")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Let the background show through every card. Tune how much just below.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // MARK: Card transparency — fade every frosted card's glass toward the background. Reactive
                // @AppStorage, so all cards (incl. the ones on this screen) update live as you drag. The
                // slider shows TRANSPARENCY (0 = solid, 100 = clear); we store the OPACITY percent.
                HStack {
                    Text("Card transparency")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    Text("\(100 - cardOpacityPercent)%")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.accent)
                }
                Slider(
                    value: Binding(
                        get: { Double(100 - cardOpacityPercent) },
                        set: { cardOpacityPercent = 100 - Int($0.rounded()) }
                    ),
                    in: 0...100, step: 1
                )
                .tint(StrandPalette.accent)
                Text("How see-through the cards (Heart Rate, Key Metrics, Recovery Vitals, …) are. Left = solid, right = clear.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                rowDivider
                backgroundImageControls
            }
        }
    }


    // MARK: - Strap

    /// spec 036 FR-14: the strap card owns the ONLY `LiveState` subscription on this screen — the
    /// ~1 Hz strap tick re-runs `SettingsLiveHost`, not the whole Settings page (SettingsView itself
    /// no longer declares `live`). The card's body reads the host's `live` param, not an env object.
    private var strapCard: some View {
        SettingsLiveHost { strapCard(live: $0) }
    }

    private func strapCard(live: LiveState) -> some View {
        SettingsSection(
            icon: "antenna.radiowaves.left.and.right",
            title: "Strap",
            blurb: "MOVA pairs directly with your WHOOP over Bluetooth: no WHOOP app, no cloud."
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    StatePill("\(strapStatusTitle(live: live))", tone: strapTone(live: live), pulsing: live.connected)
                    if let pct = live.batteryPct {
                        StatePill(live.charging == true
                                  ? "Battery \(Int(pct.rounded()))% · Charging"
                                  : "Battery \(Int(pct.rounded()))%",
                                  tone: batteryTone(pct), showsDot: false)
                    }
                    Spacer(minLength: 0)
                }
                Text(live.strapStatusDetail)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                HStack(spacing: MovaMetrics.space3) {
                    MovaButton("Re-scan", systemImage: "arrow.clockwise", kind: .primary) {
                        model.scan()
                    }

                    MovaButton("Disconnect", systemImage: "xmark.circle", kind: .secondary) {
                        model.disconnect()
                    }
                    .disabled(!live.connected && !live.bonded)
                }

#if DEBUG
                rowDivider
                // MARK: Strap log — a Settings shortcut so people don't have to hunt for it on the Live
                // screen (#507: couldn't find it on Mac; #509: same on iPhone). Same text as the Live card.
                // Debug-only: the raw diagnostic dump is kept out of production builds.
                HStack(spacing: 12) {
                    Text(String(localized: "STRAP LOG").labelCased).font(StrandFont.overline).tracking(StrandFont.overlineTracking)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                    Button("Copy") { PlatformPasteboard.copy(live.exportableLogText()) }
                        .buttonStyle(.plain).font(StrandFont.mono).foregroundStyle(StrandPalette.accent)
                    Button("Save…") {
                        Task {
                            let extra = await DebugDataDiagnostics.dynamicLines(repo: model.repo)
                            FileExport.exportText(live.exportableLogText(extraHeaderLines: extra),
                                                  suggestedName: FileExport.timestampedName("mova-strap-log", ext: "txt"))
                        }
                    }
                    .buttonStyle(.plain).font(StrandFont.mono).foregroundStyle(StrandPalette.accent)
                }
                Text("Grab this when you report a bug. It tells me what the app saw. (The full live log is also on the Live screen.)")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
#endif

                // #518: Continuous HRV capture, "Overnight only" and the HRV window picker moved to the
                // "HRV" card under Advanced (see `hrvCard`) — same @AppStorage bindings, same BLE + re-score
                // wiring, just relocated as power-user tuning rather than shown here at all times.

                // MARK: Strap name — rename the WHOOP 4.0's BLE advertising name (Harvard command set).
                if live.connected && selectedWhoopModelRaw == WhoopModel.whoop4.rawValue {
                    rowDivider
                    strapNameControl(live: live)
                }

            }
        }
    }


    /// Rename the WHOOP 4.0's BLE advertising name. Shows the current name (read back from firmware in
    /// the connect handshake → `LiveState.advertisingName`) and writes a new one via `renameStrap`. The
    /// strap reboots to apply, so the new name lands on the next connect. WHOOP 4.0 only (Harvard).
    @ViewBuilder private func strapNameControl(live: LiveState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Strap name").strandOverline()
            Text("Current: \(live.advertisingName ?? "—")")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: MovaMetrics.space3) {
                TextField("New strap name", text: $strapNameDraft)
                    .textFieldStyle(.plain)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, MovaMetrics.space3)
                    .padding(.vertical, 9)
                    .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    .disableAutocorrection(true)
                    .accessibilityLabel("New strap name")
                MovaButton("Rename", systemImage: "pencil", kind: .primary) {
                    model.ble.renameStrap(strapNameDraft)
                }
                .disabled(strapNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let status = live.renameStatus {
                Text(status)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Text("Changes the Bluetooth name your WHOOP 4.0 advertises (what you see when pairing). The strap reboots to apply, so the new name appears the next time it connects. WHOOP 4.0 only.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Shares LiveState.connectionStatus* with the sidebar footer (RootView) so the two never drift (#266).
    private func strapStatusTitle(live: LiveState) -> String { live.connectionStatusLabel }

    private func strapTone(live: LiveState) -> StrandTone {
        if live.connectionStatusIsActive { return .positive }
        if live.connectionStatusIsIdle { return .warning }
        return .critical
    }

    private func batteryTone(_ pct: Double) -> StrandTone {
        if pct <= 15 { return .critical }
        if pct <= 30 { return .warning }
        return .positive
    }

    // MARK: - Recovery (Charge baseline)

    /// Advanced recovery controls. The Recalibrate button re-anchors the whole Charge (recovery)
    /// baseline from tonight onward — the cure for a baseline poisoned by a bad first week (worn sick,
    /// or an early reading that anchored too high). It writes now (epoch SECONDS) to BOTH the
    /// `mova.hrvBaselineEpoch` and `mova.recoveryBaselineEpoch` settings the recovery engine reads, then
    /// kicks a recompute the same way the sleep-edit path does (analyzeRecent → refresh). History stays.

    private var recoveryCard: some View {
        SettingsSection(
            icon: "heart.text.square",
            title: "Recovery",
            blurb: "Your Charge score learns a personal baseline from your heart-rate variability, resting heart rate and more over time. If a bad first week set it off, you can re-learn it from tonight. Your history stays."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                MovaButton("Recalibrate Charge baseline", systemImage: "arrow.triangle.2.circlepath", kind: .secondary) {
                    showRecalibrateConfirm = true
                }

                Text("Restarts the roughly 4-night build-up for Charge and your HRV baseline from tonight. Use it if a bad first week set your baseline off. Your history stays.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Features (opt-in trackers)

    /// Opt-in, manual-first feature toggles (default OFF). Hydration tracking gates the water-log card on
    /// the Today dashboard and its detail screen, plus Apple Health water imports on iOS.
    private var featuresCard: some View {
        SettingsSection(
            icon: "drop.fill",
            title: "Features",
            blurb: "Optional trackers, off by default. Turn them on to add their cards. They stay on \(Platform.deviceNounPhrase) unless you sign in to sync."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.space2 + 2) {
                Toggle(isOn: $hydrationEnabled) {
                    Text("Hydration tracking")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .accessibilityHint("Adds a water-log card to your dashboard")

                Text("Adds a fluid log and an effort-adjusted daily goal. Log a sip, cup or bottle to fill your progress ring. Data stays on this device unless you sign in to sync.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)


                rowDivider

                // Spec 023: tri-state, not a toggle. Off stops detection; Review shows eligible bouts
                // on the Workouts "Last 24 hours" shelf for 24 h each (nothing pops up, nothing writes
                // itself); Auto silently saves confident bouts (badge "MOVA") and still shelves the rest.
                Picker("Auto-detect workouts", selection: Binding(
                    get: { PuffinFlags.autoWorkoutMode.rawValue },
                    set: { PuffinFlags.setAutoWorkoutMode(
                        PuffinFlags.AutoWorkoutMode(rawValue: $0) ?? .off) })) {
                    Text("Off").tag(PuffinFlags.AutoWorkoutMode.off.rawValue)
                    Text("Review before saving").tag(PuffinFlags.AutoWorkoutMode.review.rawValue)
                    Text("Let MOVA save workouts").tag(PuffinFlags.AutoWorkoutMode.auto.rawValue)
                }
                .pickerStyle(.menu)
                .tint(StrandPalette.accent)
                .accessibilityHint("Choose whether detected exercise waits for your save, or MOVA saves confident workouts itself")

                Text("After a sync, MOVA looks over your recent heart rate for sustained raised activity and can add eligible bouts to Workouts → Last 24 hours, where each stays saveable for 24 hours after it ends. Nothing pops up and nothing is saved until you choose it — unless you let MOVA save confident workouts itself (those carry the MOVA badge, and anything unsure still waits in the shelf). Turning this off stops detection but keeps your existing workout history. On \(Platform.deviceNounPhrase) only.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Skips sessions that overlap a saved or imported workout, including workouts from Apple Health.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                rowDivider

                Toggle(isOn: $journalReminderEnabled) {
                    Text("Journal reminder")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .accessibilityHint("Show a Today card reminding you to log your journal")

                Text("Show a Today card reminding you to log your journal")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                rowDivider

                Toggle(isOn: $workoutKeepScreenOn) {
                    Text("Keep screen on during a workout")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .accessibilityHint("Stops the screen dimming while a workout is recording")

                Text("Holds the screen awake while you're recording a workout, so your live heart rate stays visible without the device dimming. Only applies during a recording. The screen sleeps normally the rest of the time. Leaving it on does use a bit more battery, and means your unlocked screen stays visible for the whole workout, so flip it off if that's a concern.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }


    // MARK: - Backup & restore

    // MARK: - Advanced (WHOOP 5 / MG)

    // #518 (declutter): HRV tuning relocated out of the always-visible Strap card into Advanced. Same
    // @AppStorage bindings and the same BLE + re-score wiring — just tucked away as power-user tuning.
    private var hrvCard: some View {
        SettingsSection(
            icon: "waveform.path.ecg",
            title: "HRV",
            blurb: "Tune how MOVA captures and windows your heart-rate-variability reading."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                // MARK: Continuous HRV capture — keep the dense beat-to-beat (R-R) stream armed 24/7.
                Toggle(isOn: $continuousHrvEnabled) {
                    Text("Continuous HRV capture")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .onChangeCompat(of: continuousHrvEnabled) { on in model.ble.setKeepRealtimeForData(on) }
                Text("Keeps the detailed beat-to-beat heart-rate stream running all day and night, not just while a live screen is open, so MOVA captures much more for overnight HRV, recovery and sleep. Uses more battery: your strap streams heart rate continuously while connected.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                // #927 Overnight only: window-gate the continuous stream to the nightly quiet-hours window.
                if continuousHrvEnabled {
                    Toggle(isOn: $continuousHrvOvernightOnly) {
                        Text("Overnight only")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .toggleStyle(.switch)
                    .tint(StrandPalette.accent)
                    .onChangeCompat(of: continuousHrvOvernightOnly) { _ in
                        model.ble.setKeepRealtimeForData(PuffinFlags.keepRealtimeForDataEnabled)
                    }
                    Text("Runs the continuous HRV stream only during your quiet hours window (22:00–07:00 by default), roughly halving the battery cost. Daytime Stress readings will be sparser. Note: continuous background HRV capture (including daytime naps) is paused outside this window. For on-demand daytime HRV readings (including naps), use the \"Take an HRV reading\" button on the Live screen.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // HRV window (#141) — Whole night (MOVA's long-standing value) or DEEP sleep only
                // (WHOOP-style, reads lower). Unlike the Effort scale this CHANGES the number, so a switch
                // re-scores + re-baselines (like a sleep edit).
                FormRow(label: "HRV window") {
                    Picker("HRV window", selection: $hrvWindowRaw) {
                        // #153: "Night" (not "Whole night") — a single short word so the two-segment control
                        // doesn't truncate once it sizes to the row.
                        Text("Night").tag(HrvWindow.whole.rawValue)
                        Text("Deep sleep").tag(HrvWindow.deep.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("HRV window")
                    .onChangeCompat(of: hrvWindowRaw) { _ in
                        // #201/#195: analyzeRecent re-scores the recent ~21 nights' avgHrv under the new
                        // window AND re-folds the HRV baseline in the same pass, so DON'T re-anchor the
                        // baseline epoch (that reset read as "the setting is broken").
                        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
                    }
                }
                Text("Whole night is MOVA's default measure; Deep sleep pools HRV over slow-wave sleep only, reading lower and matching WHOOP. Switching re-scores your recent nights over the new window and takes effect right away once you have a few nights of data.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Entry point used by `body`. The 5/MG probe card only renders for a 5/MG (see `showFiveMGControls`,
    /// #22); the raw-sensor CSV diagnostic is split into its own card so it stays available on every
    /// model — a 4.0 owner still needs the export to share decoded streams. The SpO2 candidate card is
    /// split out the same way (see `spo2CandidateCard`'s comment) — it is NOT WHOOP-5/MG-specific.
    @ViewBuilder private var advancedCards: some View {
        liquidTodayCard
        #if os(iOS)
        todayWeatherCard
        #endif
        liveSessionsCard
        // Everyday Settings no longer carries
        // a second copy; the persisted keys and reversible disable actions remain unchanged here.
        if showFiveMGControls || model.repo.activeDeviceIsOura { spo2CandidateCard }
        if model.repo.activeDeviceIsOura { ouraAllDayLiveHRCard }   // item 27
        sleepStagingCard
        rawSensorDiagnosticsCard
    }

    /// Opt-in liquid Today redesign (default ON in this build). Off falls back to the
    /// classic dashboard immediately, no rebuild. Same data either way.
    @AppStorage("mova.liquidTodayEnabled") private var liquidTodayEnabled = true
    private var liquidTodayCard: some View {
        SettingsSection(
            icon: "drop.fill",
            title: "Liquid Today",
            blurb: "A redesigned Today screen in the new liquid language: the scores as living liquid, a time-of-day sky, and a calmer layout. Same numbers, new look."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                Toggle(isOn: $liquidTodayEnabled) {
                    Text("Liquid Today")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Replaces the Today tab with the redesigned dashboard. Turn it off any time to return to the classic dashboard. Reads the same live data from your strap.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    #if os(iOS)
    /// Opt-in Today-header weather + place (iOS only — the top-bar/header rotation it drives lives in
    /// `todayTopBar` and `TodayHeader`, which macOS doesn't render). The only Today surface that
    /// touches the network; off by default like every network-bound feature.
    @AppStorage(HeaderWeather.enabledKey) private var todayHeaderWeather = true
    private var todayWeatherCard: some View {
        SettingsSection(
            icon: "cloud.sun.fill",
            title: "Today weather & place",
            blurb: "Rotates local weather and your city into the Today header, a few seconds each."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                Toggle(isOn: $todayHeaderWeather) {
                    Text("Today weather & place")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("MOVA asks for location the first time; your approximate coordinates are sent only to Open-Meteo to fetch the forecast — nothing else uses them.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    #endif

    /// Live Sessions — the silent-guardian in-workout coach. Default ON; off removes the Start-session
    /// control entirely. Same key the Today entry reads (`LiveSessionPrefs.enabledKey`).
    @AppStorage(LiveSessionPrefs.enabledKey) private var liveSessionsEnabled = true
    private var liveSessionsCard: some View {
        SettingsSection(
            icon: "shield.lefthalf.filled",
            title: "Live Sessions",
            blurb: "A one-tap guarded workout: the strap watches your heart rate against a band gated on today's Charge, and only ever buzzes to correct course. Silence means you're on track."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                Toggle(isOn: $liveSessionsEnabled) {
                    Text("Live Sessions")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Silence-first strap coaching during workouts.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Sleep staging engine. V2 (the transparent cardiorespiratory recipe) is the DEFAULT after a 44-subject
    /// cross-subject benchmark; model-agnostic — it works on WHOOP 4 and 5 — so it renders on every strap.
    /// Turning the toggle OFF falls back to the older V1 percentile-band stager; either way only future
    /// (and re-derived) nights are affected.
    private var sleepStagingCard: some View {
        SettingsSection(
            icon: "bed.double.fill",
            title: "Sleep staging",
            blurb: "How MOVA splits a night into light / deep / REM. The V2 recipe is the default; turn it off to fall back to the older V1 staging."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                Toggle(isOn: $sleepStagerV2Enabled) {
                    Text("Sleep staging (V2)")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("A transparent cardiorespiratory recipe that recovers deep and REM better than the older V1 staging, and is now the default. It only changes how already-detected nights are split into stages (detection and scores are unchanged); turn it off to fall back to V1. Takes effect on the next nights staged.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                rowDivider

                // MARK: Motion-aware wake refinement (#364 follow-up) — default OFF.
                Toggle(isOn: $motionAwareWakeEnabled) {
                    Text("Motion-aware wake refinement")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Reviews each scored wake block for real evidence of getting up (walking cadence, a change in body position) instead of just a heart-rate rise. A wake block with no locomotion and a stable posture — a hot night, a brief turn-over — is folded back into light sleep; a real get-up is left alone. Self-checks how much motion detail your strap actually recorded and stays off on a night that's too sparse to trust (older WHOOP 4.0 firmware, mainly). Off by default; takes effect on the next nights staged.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// SpO2 candidate display (#103/queue-11a) — split out of the WHOOP 5/MG research card
    /// `fiveMGCard` (2026-08-23; #1709 removed that card's call site and #2417 its body): the toggle's
    /// own copy has covered Oura since `89c8533b` ("Blood Oxygen: strap estimate (WHOOP 5/MG, Oura)"),
    /// but it stayed nested inside the WHOOP-5/MG-only card, gated by `showFiveMGControls` — so an
    /// Oura-only install (no WHOOP 5/MG ever connected) could never reach it. `metricSeries` confirmed
    /// zero `spo2_candidate` rows ever written on such an install despite pass-2 scoring running daily,
    /// and a full screenshot sweep of Settings confirmed the section never renders. Same split as
    /// `rawSensorDiagnosticsCard` just below (#22) — this card shows for a 5/MG OR an active Oura
    /// device, not just a 5/MG.
    private var spo2CandidateCard: some View {
        SettingsSection(
            icon: "lungs.fill",
            title: "Blood Oxygen",
            blurb: "Surfaces a device-conditional, unverified SpO₂ estimate in the Blood Oxygen tile when no calibrated reading exists."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                Toggle(isOn: $spo2CandidateDisplayEnabled) {
                    Text("Blood Oxygen: strap estimate (WHOOP 5/MG, Oura)")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .onChangeCompat(of: spo2CandidateDisplayEnabled) { _ in
                    // Re-score immediately so the candidate is computed and persisted on this
                    // toggle flip — without this the user waits up to 15 min for the next analyze
                    // loop, and the Blood Oxygen tile stays blank in the meantime. Same pattern as
                    // the HRV window toggle above (analyzeRecent → refresh).
                    Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
                }
                Text("Your WHOOP 5.0/MG sends a strap-computed SpO₂ percentage (the @82 candidate byte) every second — an 8-night independent validation tracked it at corr +0.99 against the WHOOP app, but two nights on the original test device moved the OPPOSITE direction, so device/firmware variance is unresolved. An Oura ring's own SpO₂ reading runs high on the wire (over 100% on a fifth to a half of samples on a clean night); this instead surfaces the ring's mean with each sample capped at 100% first, which has matched the Oura app's own displayed value on every full night checked against it so far, though only a few nights. Turning this on surfaces whichever applies to your device as \"strap estimate (unverified)\" in the Blood Oxygen tile when no calibrated import exists. It never feeds recovery or illness scoring. WHOOP 4.0 has no @82 stream, so this does nothing there.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Item 27: keep the Oura ring in daytime-HR mode while the screen is off during the DAY. The ring
    /// produces daytime heart rate (and the beats behind windowed rMSSD) only while a client holds that
    /// mode, so the screen-keyed suspend that protects the night suite also empties a pocketed-phone day.
    /// ON stands the hold down only for the learned night band; OFF is today's behaviour. Oura-only.
    private var ouraAllDayLiveHRCard: some View {
        SettingsSection(
            icon: "waveform.path.ecg",
            title: "Oura ring all-day heart rate",
            blurb: "Oura ring only. Keeps your ring measuring heart rate through the day, standing it down only for your night. A WHOOP strap is not affected."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                Toggle(isOn: $ouraAllDayLiveHREnabled) {
                    Text("Oura ring: all-day heart rate & HRV")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Your Oura ring only measures daytime heart rate while MOVA keeps it in that mode, and MOVA stops asking whenever the screen has been off for five minutes — which protects the ring's own sleep tracking at night, but also leaves a pocketed phone's day blank on the Heart Rate and HRV charts. On, MOVA keeps asking through the day and stops only for your usual night, learned from your sleep history (an hour before your typical bedtime to an hour after your usual wake), so the night is unchanged. Costs ring battery: the ring runs its own optical sensor all day. Until enough nights are learned it behaves as if off. Off by default.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Diagnostics (every model)

    /// Raw-sensor CSV export — a read-only diagnostic over the decoded streams MOVA already stores
    /// (HR, R-R, motion, steps, PPG-HR, SpO₂, skin temp, resp, events). Split out of the 5/MG card so it
    /// stays visible on EVERY model (#22): a WHOOP 4.0 owner still needs this to share decoded data.
    private var rawSensorDiagnosticsCard: some View {
        SettingsSection(
            icon: "doc.text.magnifyingglass",
            title: "Diagnostics",
            blurb: "A read-only export of the decoded sensor streams MOVA already stores. Works on any strap. Nothing is written to your device, and nothing is uploaded."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.rowSpacing) {
                // MARK: Export raw sensor data (CSV) — a read-only diagnostic over the decoded streams
                // MOVA already stores (HR, R-R, motion, steps, PPG-HR, SpO₂, skin temp, resp, events).
                Button {
                    data.exportRawSensorCSV(repo: model.repo)
                } label: {
                    if data.rawCsvBusy {
                        HStack(spacing: MovaMetrics.space1 + 2) {
                            ProgressView().controlSize(.small)
                            Text("Exporting…")
                        }
                    } else {
                        Label("Export raw sensor data (CSV)", systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(MovaButtonStyle(.secondary))
                .disabled(data.rawCsvBusy)

                #if os(macOS)
                if let url = data.lastRawCsvURL {
                    MovaButton("Reveal in Finder", systemImage: "folder", kind: .secondary) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                #endif

                Text("Dumps the last 24 hours of decoded per-sample sensor streams (heart rate, R-R, motion, steps, SpO₂, skin temperature, respiration, events) to a single CSV. All on \(Platform.deviceNounPhrase), nothing uploaded. Share it to help prototype and test sleep, activity and strength algorithms.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }


    private var backupCard: some View {
        SettingsSection(
            icon: "externaldrive.fill",
            title: "Backup & restore",
            blurb: "Move all your MOVA data to another machine. Export saves everything (history, sleeps, workouts, settings) to a single file you can copy across; import replaces \(Platform.deviceNounPhrase)'s data with a backup."
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                // Three labelled buttons must share a narrow iPhone row without wrapping mid-word
                // (the labels otherwise broke to one character per line). Equal width + shrink-to-fit
                // keeps each on a single line. On iPhone the SF Symbol icons were the main space-thief
                // (~90pt/button) and there's no room for them in a 3-up row, so we drop to icon-less
                // text there; macOS is wide enough to keep the icons. No trailing Spacer/ProgressView
                // inside this HStack — either would steal a share of the equal-width row. (#188)
                HStack(spacing: MovaMetrics.space3) {
                    Button {
                        data.runExport(repo: model.repo)
                    } label: {
                        backupButtonLabel(String(localized: "Export…"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(MovaButtonStyle(.primary, fullWidth: true))
                    .disabled(data.busy)

                    Button {
                        data.runImport()
                    } label: {
                        backupButtonLabel(String(localized: "Import…"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(MovaButtonStyle(.secondary, fullWidth: true))
                    .disabled(data.busy)

                    Button {
                        data.runCsvExport(repo: model.repo)
                    } label: {
                        backupButtonLabel(String(localized: "Export CSV…"), systemImage: "tablecells")
                    }
                    .buttonStyle(MovaButtonStyle(.secondary, fullWidth: true))
                    .disabled(data.busy)
                }

                if data.busy {
                    HStack(spacing: MovaMetrics.space2) {
                        ProgressView().controlSize(.small)
                        Text("Working…")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(StrandPalette.textTertiary)
                        .font(.system(size: 13))
                        .accessibilityHidden(true)
                    Text("Importing overwrites everything currently on \(Platform.deviceNounPhrase). Your old data is kept in a side file just in case. MOVA needs a relaunch for an import to take effect. Export CSV writes a WHOOP-format zip of your days, sleeps, workouts and journal that re-imports into MOVA on Mac, iPhone, or Android. On-device computed rows are marked APPROXIMATE in its Source column; the full backup stays the lossless restore path.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // #644: .movabak is a plain ZIP, not an encrypted container — anyone who gets the file
                // can open it in any archive tool. Say so plainly next to the Export button, rather than
                // let people assume the file itself is protected once it leaves the device (e.g. dropped
                // into a cloud-synced folder).
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarning)
                        .font(.system(size: 13))
                        .accessibilityHidden(true)
                    Text("This is a plain, unencrypted archive — anyone who gets the file can open it with any zip tool. Store it somewhere you trust.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.statusWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Reach the scheduled / folder-based Backup & Sync screen (back up to a chosen folder on
                // demand or about once a day, restore from a snapshot in that folder).
                NavigationLink {
                    BackupSyncView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "externaldrive.fill.badge.icloud")
                            .accessibilityHidden(true)
                        Text("Backup & Sync to a folder…")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.accent)
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("Open Backup and Sync to a folder")
            }
        }
    }

    // Equal-width, single-line label for the three Backup buttons. iPhone is too narrow to fit
    // an icon + text three-up, so it goes icon-less there; macOS keeps the SF Symbol. (#188)
    @ViewBuilder
    private func backupButtonLabel(_ title: String, systemImage: String) -> some View {
        // The MovaButtonStyle (fullWidth) owns the width + padding; the label just supplies the
        // content and the single-line shrink-to-fit so the 3-up iPhone row never wraps mid-word (#188).
        Label(title, systemImage: systemImage)
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    // MARK: - About

    /// The real marketing version straight from the bundle (CFBundleShortVersionString, set from
    /// project.yml MARKETING_VERSION), so the About pill can never go stale the way a hand-edited
    /// Swift constant can. Mirrors how Android's pill reads BuildConfig.VERSION_NAME. Falls back to
    /// the hand-maintained changelog version only if the Info.plist key is somehow missing.
    private var bundleVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? AppChangelog.currentVersion
    }

    private var aboutCard: some View {
        SettingsSection(
            icon: "info.circle.fill",
            title: "About",
            blurb: "MOVA: Your data, our cloud — or fully offline."
        ) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Text(verbatim: "Neo")
                        .font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                    StatePill("v\(bundleVersionString)", tone: .neutral, showsDot: false)
                    Spacer()
                    MovaButton("What's new", systemImage: "sparkles", kind: .secondary) {
                        showWhatsNew = true
                    }
                }

                // How MOVA works — the plain-English primer: how sleep is sorted, how scores +
                // calibration work, what recording means, and where the provenance badges come
                // from. The "?" entry point to the four-section explainability primer.
                Button {
                    showHowMovaWorks = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("How MOVA works")
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Sleep sorting, scores, recording, and where your numbers come from.")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("How MOVA works")

                // How your scores work — the honest explainer for Charge / Effort / Rest and the
                // confidence labels. Always reachable here, mirroring the "What's new" affordance.
                Button {
                    showScoringGuide = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("How your scores work")
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Charge, Effort and Rest (and how they differ from WHOOP).")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("How your scores work")

                // About Apple Watch data: the honest capability/confidence page for running MOVA off
                // just an Apple Watch (what it's great at, where it's lighter than a strap, why recovery
                // calibrates, the SpO₂ caveat). Its primary action opens the watch setup + Health
                // permission flow. Renders the same on macOS and iOS (pure reference content); the setup
                // sheet itself does the iOS-only HealthKit request.
                NavigationLink {
                    AppleWatchAboutView(onStartSetup: { showAppleWatchSetup = true })
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "applewatch")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("About Apple Watch data")
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Use MOVA with just an Apple Watch. What it's great at, and where it's lighter than a strap.")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("About Apple Watch data")

                // Storage (#590) — on-device space breakdown (database, leftover import Inbox, stranded
                // temp files) plus a one-tap clean-up. iOS is where "Documents & Data" can balloon after
                // an Apple Health import; it compiles + reads fine on macOS too, so the link is unconditional.
                NavigationLink {
                    StorageView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "internaldrive")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Storage")
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Where MOVA's on-device space is going, and a one-tap clean-up.")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("Storage")

                rowDivider

                VStack(alignment: .leading, spacing: 6) {
                    Text("Built by").strandOverline()
                    attribution(repo: "Evoveo Tech", note: String(localized: "MOVA platform"))
                }
            }
        }
    }

    private func attribution(repo: String, note: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(StrandPalette.accent)
                .accessibilityHidden(true)
            Text(repo)
                .font(StrandFont.mono(12))
                .foregroundStyle(StrandPalette.textPrimary)
            Text("· \(note)")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Shared bits

    private var rowDivider: some View {
        Rectangle()
            .fill(StrandPalette.hairline)
            .frame(height: 1)
            .padding(.vertical, 4)
    }
}

/// spec 036 FR-14: the ONLY `LiveState` subscriber on the Settings screen. A strap's ~1 Hz publish
/// re-runs this leaf's `content(live)` — one strap card — instead of the whole page (the
/// `BondStatePill`/`DeviceSyncStatusCard` precedent).
private struct SettingsLiveHost<Content: View>: View {
    @EnvironmentObject private var live: LiveState
    @ViewBuilder let content: (LiveState) -> Content
    var body: some View { content(live) }
}

// MARK: - Advanced disclosure (S3)

/// The persisted defaults for the Settings "Advanced" disclosure. Pulled out so the one fact that must
/// never regress, that a fresh install lands COLLAPSED, is a single testable constant. The key matches
/// the Android `SettingsDisclosurePrefs.KEY` suffix so a backup/restore round-trip carries the choice.
enum SettingsDisclosureDefaults {
    static let advancedOpenKey = "settingsAdvancedOpen"
    static let advancedOpenDefault = false
}

/// A collapsible group that tucks the lower-frequency settings sections behind one tap. It is NOT a
/// section card itself (the cards it wraps keep their own `SettingsSection` chrome). It's just a
/// header row + a default-collapsed reveal, modelled on the "Advanced" disclosure group. Nothing is
/// removed: collapsed simply means the wrapped sections aren't drawn until the row is tapped open.
/// A custom header (not SwiftUI's `DisclosureGroup`) is used so it matches MOVA's near-black
/// instrument look, which the system control's tint and inset don't.
private struct SettingsDisclosureGroup<Content: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @Binding var isExpanded: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.sectionSpacing) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .center, spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(subtitle)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: MovaMetrics.space2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows the advanced settings sections")
            .accessibilityAddTraits(.isButton)

            if isExpanded {
                content()
            }
        }
    }
}

// MARK: - Section card

/// A grouped settings card: a "Settings" overline + icon + title header, an explanatory blurb,
/// then content. The surface stays neutral; accent blue is reserved for the icon and controls.
private struct SettingsSection<Content: View>: View {
    let icon: String
    let title: LocalizedStringKey
    let blurb: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        StrandCard(padding: MovaMetrics.space5) {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings").strandOverline()
                    HStack(spacing: MovaMetrics.space2 + 2) {
                        Image(systemName: icon)
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text(title)
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                Text(blurb)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                content()
            }
        }
    }
}


// MARK: - Steps estimate calibration

/// Small shared formatters for the steps-estimate calibration UI — kept apart from the sheet so the
/// Profile-card summary row and the sheet agree on the confidence wording. Mirrors the Android
/// `StepsCalibrationFormat` object.
enum StepsCalibrationFormat {
    /// A 0–1 confidence as Low / Medium / High — the honest read-out the sheet and the summary row share.
    /// Thirds: < 0.34 Low, < 0.67 Medium, else High. A manual coefficient is confidence 1.0 → "High".
    static func confidenceLabel(_ confidence: Double) -> String {
        switch confidence {
        case ..<0.34: return String(localized: "Low")
        case ..<0.67: return String(localized: "Medium")
        default:      return String(localized: "High")
        }
    }
}

/// One recent day's estimated-vs-phone steps comparison row, for the sheet's accuracy table.
struct StepsComparisonRow: Identifiable {
    let day: String          // yyyy-MM-dd
    let estimated: Int
    let actual: Int
    var id: String { day }
    /// Signed error of the estimate against the phone count, as a percentage (estimate − actual) / actual.
    var errorPct: Double { actual > 0 ? Double(estimated - actual) / Double(actual) * 100 : 0 }
}

/// WHOOP 4.0 steps-ESTIMATE calibration — honest explainer + current fit + a recent estimated-vs-phone
/// table + a manual coefficient override with a live preview. Presented as a sheet from Settings →
/// Profile → "Steps estimate". Reads the SAME data the engine fits against (the computed `steps_est`
/// series and the phone's `steps`), never recomputing the headline. Mirrors Android `StepsCalibrationScreen`.
// Internal (not file-private) so the Today Steps tile can present the SAME calibration sheet directly
// when it's showing an ESTIMATE for a WHOOP 4.0 user — one shared entry point, no duplicated screen (H6).
struct StepsCalibrationSheet: View {
    let repo: Repository
    let onClose: () -> Void
    @EnvironmentObject var profile: ProfileStore

    /// Recent days that have BOTH an estimate and a real phone step count, newest first — the accuracy table.
    @State private var comparison: [StepsComparisonRow] = []
    /// A representative recent motion volume (median of recent days' motion), used so the manual-coefficient
    /// preview reflects a TYPICAL day. nil until loaded / no recent estimated day with a known motion.
    @State private var sampleMotion: Double?

    /// The draft manual coefficient the slider edits, committed to ProfileStore on release. 0 = auto-fit.
    @State private var draftManual: Double = 0
    @State private var didLoad = false

    /// The strap has banked no motion, and we have looked.
    ///
    /// Named once because two places depend on it and they must stay exactly complementary: the
    /// no-motion banner appears, and the calibration countdown does NOT. Written as two separate
    /// expressions they drifted immediately — the guard's first draft tested `sampleMotion == nil`
    /// alone, which is also true during the load, so the countdown vanished in a window where the
    /// banner had not appeared yet and the card explained nothing at all.
    private var strapHasNoMotion: Bool { didLoad && sampleMotion == nil }

    /// #107: the sheet's guidance depends on the strap family. A WHOOP 4.0 streams motion automatically, so
    /// "let it sync" is right; a 5/MG only streams motion once the R22 deep-data unlock is on, so
    /// the 4.0 advice is futile there and the empty state must say so instead.
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    private var is5MG: Bool { selectedWhoopModelRaw == WhoopModel.whoop5mg.rawValue }

    /// The coefficient the slider's max anchors to — generous headroom over whatever the auto-fit found so
    /// a manual nudge in either direction is reachable. Floor keeps the slider usable before any fit.
    private var sliderMax: Double {
        max(profile.stepsCalibrationCoefficient, profile.stepsManualCoefficient, 50) * 2
    }

    @ViewBuilder var body: some View {
        #if os(iOS)
        if NeoDesign.enabled {
            SettingsStepsPage(is5MG: is5MG, noMotion: strapHasNoMotion ? (noMotionLead, noMotionAction) : nil,
                              comparison: comparison, sampleMotion: sampleMotion, sliderMax: sliderMax,
                              draftManual: $draftManual, onClose: onClose)
                .task { await loadIfNeeded() }
        } else {
            classicBody
        }
        #else
        classicBody
        #endif
    }

    private var classicBody: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(StrandPalette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.sectionSpacing) {
                    explainerCard
                    if strapHasNoMotion { noMotionNote }
                    currentFitCard
                    comparisonCard
                    manualAdjustCard
                }
                .padding(20)
            }
            Divider().overlay(StrandPalette.hairline)
            footerBar
        }
        #if os(macOS)
        .frame(width: 560, height: 680)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .movaSheetPresentation(largeFirst: true)
        #endif
        .background(StrandPalette.surfaceBase)
        .task { await loadIfNeeded() }
    }

    // MARK: Header / footer

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "STEPS ESTIMATE").labelCased).font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textTertiary)
                Text("Calibrate your steps").font(StrandFont.rounded(26, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(is5MG ? "WHOOP 5.0 / MG · motion → steps" : "WHOOP 4.0 · motion → steps").font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(20)
    }

    private var footerBar: some View {
        HStack {
            Spacer()
            Button(action: onClose) {
                Text("Done").frame(minWidth: 120)
            }
            .buttonStyle(MovaButtonStyle(.primary))
            .keyboardShortcut(.defaultAction)
        }
        .padding(MovaMetrics.space4)
    }

    // MARK: Cards

    /// The honest "it's an estimate, not a step counter" framing — reused verbatim from the engine doc.
    private var explainerCard: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("How this works", systemImage: "figure.walk.motion")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(is5MG
                     ? String(localized: "MOVA estimates your steps from your WHOOP's stored motion, calibrated to your phone's step count. It's an estimate, not a hardware step counter; normal WHOOP 5/MG history sync supplies the motion data.")
                     : String(localized: "MOVA estimates your steps from your WHOOP's motion, calibrated to your phone's step count. It's an estimate, not a step counter. A WHOOP 4.0 doesn't transmit steps."))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("On the days your phone also counted steps, MOVA learns how much your motion maps to steps, then applies that to the strap-only days. The more matching days it has, the more it trusts the estimate.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Shown when the strap has banked NO motion yet (sampleMotion is nil) — the real reason a fresh
    /// WHOOP 4.0 shows zero steps (#37). Steps are built from the strap's synced motion
    /// history, so without a backfill there is nothing to estimate from — calibration can't help yet.
    ///
    /// #107: family-aware. A 4.0 streams motion automatically → "let it sync" is right. A 5/MG only streams
    /// motion once the R22 deep-data unlock is ON — so on a 5/MG the honest advice is "turn that on
    /// and reconnect", not "wait for a sync" (which never comes). Imports don't supply strap motion either.
    private var noMotionNote: some View {
        MovaCard(tint: StrandPalette.metricAmber) {
            VStack(alignment: .leading, spacing: 10) {
                Label("No motion synced yet", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(noMotionLead)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(noMotionAction)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The "why it's empty" line — a 5/MG needs the deep-data unlock before it streams motion at all.
    private var noMotionLead: String {
        if is5MG {
            return String(localized: "We're not seeing motion from your WHOOP 5.0 / MG yet. Keep MOVA connected and let strap history finish syncing; the R22 flags are not required. Account or Apple Health imports do not contain the raw strap motion this estimate needs.")
        }
        return String(localized: "We're not seeing any motion from your strap yet. Steps are estimated from your WHOOP's banked motion history, so your strap needs to sync that history before MOVA has anything to count.")
    }

    /// The "what to do" line — a 5/MG needs a full strap-history sync before banked motion can calibrate.
    private var noMotionAction: String {
        if is5MG {
            return String(localized: "Open MOVA near the strap and let WHOOP 5/MG history finish syncing. The step estimate and calibration fill in once enough stored motion has arrived.")
        }
        return String(localized: "Open MOVA near your strap and let it catch up (a full history sync can take a while on first run). Once a day or two of motion lands, your step estimate and the calibration below will start to fill in.")
    }

    /// The current calibration read-out: coefficient, sample days, and a Low/Medium/High confidence —
    /// or, if nothing's fit yet and no manual value is set, an honest "what we still need" prompt.
    private var currentFitCard: some View {
        MovaCard(tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Current calibration").strandOverline()
                if profile.stepsCalibrationCoefficient > 0 || profile.stepsManualCoefficient > 0 {
                    let coeff = profile.stepsManualCoefficient > 0
                        ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(format: "%.1f", coeff))
                            .font(StrandFont.number(30))
                            .foregroundStyle(StrandPalette.accent)
                        Text("steps per motion unit")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    if profile.stepsManualCoefficient > 0 {
                        statLine(String(localized: "Source"), String(localized: "Manual (you set this by hand)"))
                    } else {
                        statLine(String(localized: "Fitted from"),
                                 profile.stepsCalibrationSampleDays == 1
                                     ? String(localized: "1 day your phone also counted")
                                     : String(localized: "\(profile.stepsCalibrationSampleDays) days your phone also counted"))
                        statLine(String(localized: "Confidence"), "\(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) · \(Int((profile.stepsCalibrationConfidence * 100).rounded()))%")
                    }
                } else {
                    Text("Not calibrated yet")
                        .font(StrandFont.bodyNumber)
                        .foregroundStyle(StrandPalette.textPrimary)
                    // Only ask for phone-step days when phone-step days are what is actually missing.
                    //
                    // A step estimate is `motion * coefficient` (`StepsEstimateEngine.estimate`) and a
                    // calibration point is the ratio `steps / motion`, so BOTH halves are required. With no
                    // banked strap motion neither the estimate nor the fit can move however many days the
                    // phone counts. The countdown below then names the half the user already has and hides
                    // the half they do not — a field report asked whether entering Apple Health steps by
                    // hand would start the calibration, which is exactly the conclusion it invites.
                    //
                    // The no-motion banner at the top of this sheet already explains the real blocker, so
                    // the honest move is to stop competing with it rather than to add more copy.
                    if !strapHasNoMotion {
                    // #589: a concrete countdown instead of a vague "a few days". Headline comes straight
                    // from the engine's needsMoreDays state so the wording matches the Today steps tile.
                    // #693: drive `have` off `profile.stepsCalibrationSampleDays` — the value the engine
                    // persists for the not-yet-calibrated case (IntelligenceEngine.swift sets it to the
                    // usable-day `have`, the SAME source the Today tile reads). `usableMatchedDays` can't be
                    // used here: `loadIfNeeded` early-returns before computing it when coeff == 0 (no fit
                    // yet), so it would always read 0 and the card was stuck on "Need 3 more days".
                    Text(StepsEstimateEngine.CalibrationStatus
                        .needsMoreDays(have: profile.stepsCalibrationSampleDays,
                                       need: StepsEstimateEngine.minCalibrationDays)
                        .headline)
                        .font(StrandFont.bodyNumber)
                        .foregroundStyle(StrandPalette.accent)
                    Text("These are the days where your phone also counted steps, so MOVA can learn how your motion maps to steps. Or set the coefficient manually below.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// The accuracy table: recent days that have BOTH an estimate and a phone count, side by side, so the
    /// user can SEE how close the estimate runs. Empty until enough both-have days exist.
    private var comparisonCard: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Estimated vs your phone").strandOverline()
                if comparison.isEmpty {
                    Text("No days yet where both MOVA and your phone counted steps. Once your phone logs a few days alongside the strap, they'll appear here so you can see how close the estimate is.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    // Column header.
                    HStack {
                        Text("Day").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Est.").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 64, alignment: .trailing)
                        Text("Phone").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 64, alignment: .trailing)
                        Text("Δ").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    ForEach(comparison) { row in
                        HStack {
                            Text(Self.shortDay(row.day))
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Self.grouped(row.estimated))
                                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                                .frame(width: 64, alignment: .trailing)
                            Text(Self.grouped(row.actual))
                                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                                .frame(width: 64, alignment: .trailing)
                            Text(String(format: "%+.0f%%", row.errorPct))
                                .font(StrandFont.captionNumber)
                                .foregroundStyle(abs(row.errorPct) <= 15
                                                 ? StrandPalette.metricCyan : StrandPalette.statusWarning)
                                .frame(width: 52, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(Self.shortDay(row.day)): estimated \(row.estimated) steps, phone \(row.actual) steps, \(Int(row.errorPct.rounded())) percent difference")
                    }
                    Text("These days are excluded from the estimate (your phone's real count is shown instead). They're here only so you can judge the estimate's accuracy.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
    }

    /// Manual override: a slider bound to a draft, committed on release, with a live preview of what a
    /// typical recent day would estimate at the chosen coefficient. 0 returns to auto-fit.
    private var manualAdjustCard: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Adjust manually").strandOverline()
                Text("Override the automatic fit with your own steps-per-motion value. Useful if your phone has no step history to learn from, or the estimate runs consistently high or low. Set it back to auto by dragging to the far left.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(draftManual > 0 ? String(format: "%.1f", draftManual) : String(localized: "Auto"))
                        .font(StrandFont.number(24))
                        .foregroundStyle(draftManual > 0 ? StrandPalette.accent : StrandPalette.textSecondary)
                    Text(draftManual > 0 ? "steps / motion unit" : "fit from your phone")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                    Spacer()
                }

                Slider(value: $draftManual, in: 0...sliderMax, step: 0.5) {
                    Text("Manual steps coefficient")
                } minimumValueLabel: {
                    Text("Auto").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                } maximumValueLabel: {
                    Text("High").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                } onEditingChanged: { editing in
                    // Commit on release — snap a tiny drag back to 0 (auto) so "auto" is reachable.
                    if !editing { profile.stepsManualCoefficient = draftManual < 0.5 ? 0 : draftManual }
                }
                .tint(StrandPalette.accent)
                .accessibilityValue(draftManual > 0
                                    ? "\(String(format: "%.1f", draftManual)) steps per motion unit"
                                    : "Automatic")

                // Live preview: a typical recent day re-estimated at the draft coefficient.
                if let motion = sampleMotion {
                    let effective = draftManual > 0 ? draftManual : profile.stepsCalibrationCoefficient
                    if effective > 0 {
                        let preview = Int((motion * effective).rounded())
                        statLine(String(localized: "A typical recent day"),
                                 draftManual > 0
                                     ? String(localized: "≈ \(Self.grouped(preview)) steps at this setting")
                                     : String(localized: "≈ \(Self.grouped(preview)) steps (auto)"))
                    }
                }
                if draftManual > 0 {
                    Text("Takes effect on the next analytics pass (after the next sync).")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    /// A small "label … value" line shared by the fit + preview cards.
    private func statLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            Spacer(minLength: 12)
            Text(value).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: Data

    /// Build the comparison table + a typical-day motion, once. The engine stores `steps_est` ONLY for
    /// strap-only days (a phone-covered day uses the phone's real count), so an estimate and a phone count
    /// never co-exist in storage. To still SHOW "how close the estimate is", we reconstruct what the
    /// estimate WOULD have been on recent phone-covered days: read each day's motion volume the same way
    /// the engine does (gravity over [localMidnight, +24h)) and run the public `StepsEstimateEngine` with
    /// the live calibration. This reuses the engine, never invents a number, and needs no extra storage.
    private func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true
        draftManual = profile.stepsManualCoefficient

        // Effective calibration in force right now: a manual override wins, else the persisted auto-fit.
        let coeff = profile.stepsManualCoefficient > 0
            ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient

        // Phone reference steps from Apple Health daily rows (steps > 0 only), newest first.
        let appleRows = await repo.appleDailyRows()
        let phoneDays = appleRows
            .compactMap { row -> (day: String, steps: Int)? in
                guard let s = row.steps, s > 0 else { return nil }
                return (row.day, s)
            }
            .sorted { $0.day > $1.day }

        // Reconstruct the estimate for the most recent phone-covered days, motion-by-motion.
        guard coeff > 0 else { return }
        let cal = StepsEstimateEngine.Calibration(coefficient: coeff,
                                                  sampleDays: profile.stepsCalibrationSampleDays,
                                                  confidence: profile.stepsCalibrationConfidence,
                                                  manual: profile.stepsManualCoefficient > 0)
        let dayParser = DateFormatter(); dayParser.locale = Locale(identifier: "en_US_POSIX"); dayParser.dateFormat = "yyyy-MM-dd"
        let calendar = Calendar.current
        var rows: [StepsComparisonRow] = []
        var motions: [Double] = []
        for entry in phoneDays.prefix(10) {           // scan a few extra to fill 7 after motion gaps
            guard let dayDate = dayParser.date(from: entry.day) else { continue }
            let mid = Int(calendar.startOfDay(for: dayDate).timeIntervalSince1970)
            // #1643: the UNION, not `repo.deviceId` alone — a re-added strap leaves motion under both the
            // active id and the canonical one, and reading either by itself makes this screen disagree
            // with the estimator it is supposed to be reconstructing.
            let grav = await repo.gravitySamplesUnion(from: mid, to: mid + 86_400 - 1)
            let motion = StepsEstimateEngine.dayMotionIntensity(grav)
            guard motion > 0, let est = StepsEstimateEngine.estimate(motion: motion, calibration: cal) else { continue }
            motions.append(motion)
            rows.append(StepsComparisonRow(day: entry.day, estimated: est, actual: entry.steps))
            if rows.count >= 7 { break }
        }
        comparison = rows
        // #693: the "Need N more days…" countdown is now driven by `profile.stepsCalibrationSampleDays`
        // (the engine-persisted usable-day count, read directly in the card) — NOT a local match count
        // computed here. This scan reaches here ONLY when coeff > 0 (already calibrated), so a local count
        // would never reflect the not-yet-calibrated state the countdown describes. The rows still feed the
        // accuracy table (`comparison`) above.

        // Typical recent day's motion for the live preview = median of the motions we just measured.
        if !motions.isEmpty {
            let s = motions.sorted()
            sampleMotion = s[s.count / 2]
        }
    }

    // MARK: Formatting

    static func grouped(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    /// "yyyy-MM-dd" → "EEE d MMM" for the table's day column.
    static func shortDay(_ key: String) -> String {
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_US_POSIX"); inF.dateFormat = "yyyy-MM-dd"
        guard let d = inF.date(from: key) else { return key }
        let outF = DateFormatter(); outF.dateFormat = "EEE d MMM"
        return outF.string(from: d)
    }
}

// MARK: - Two-column form row

/// Label on the left, control on the right — the two-column form feel.
private struct FormRow<Control: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: MovaMetrics.space4) {
            Text(label)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            control()
                .layoutPriority(1)
        }
        .frame(minHeight: 32)
    }
}

// MARK: - Data actions

/// The Settings actions that work on stored data, and what they say afterwards. The Mac page and the iPhone
/// pages share it, so both run the same steps and show the same messages.
@MainActor
final class SettingsDataActions: ObservableObject {
    @Published var busy = false
    @Published var alertTitle = ""
    @Published var alertMessage = ""
    @Published var showAlert = false
    /// #1807: a restore refused ONLY for size is recoverable, so it gets its own two-button alert rather
    /// than the shared single-OK one every other backup outcome uses.
    @Published var showOversizeConfirm = false
    @Published var oversizeMessage = ""

    /// Raw-sensor CSV export (#308/#276/#322). Holds the last-written file so macOS can "Reveal in Finder".
    @Published var rawCsvBusy = false
    @Published var lastRawCsvURL: URL?

    /// Write the recalibration anchor and trigger a recompute. Re-anchors EVERY baseline that feeds
    /// Charge — HRV plus resting HR / respiration / skin temp — by writing now (epoch SECONDS) to both
    /// `mova.hrvBaselineEpoch` and `mova.recoveryBaselineEpoch` via the single cross-platform source of
    /// truth (`Baselines.recalibrateRecoveryBaselines`). No stored day is deleted; only the day the
    /// baselines re-learn from moves. Then re-score + refresh so the change is reflected without a
    /// relaunch (same path as a sleep edit), and Today honestly shows the building/calibrating state.
    func recalibrateCharge(model: AppModel) {
        Baselines.recalibrateRecoveryBaselines()
        Task {
            await model.intelligence.analyzeRecent()
            await model.repo.refresh()
        }
        alertTitle = String(localized: "Charge baseline recalibrating")
        alertMessage = String(localized: "MOVA will re-learn your baseline from tonight's data onward. Your history is kept, and it takes a few nights to settle.")
        showAlert = true
    }

    /// Export the last 24h of decoded sensor streams for the connected strap to a CSV, then save (macOS
    /// NSSavePanel) or share (iOS share sheet). This is the only exporter left on this screen: the Puffin
    /// capture export that shared the shape went with the research card in #2417.
    ///
    /// The strap id comes from `repo.deviceId`, NOT `model.deviceId`. The latter is a hardcoded
    /// `let "my-whoop"`; the former is seeded with it and then re-pointed to the registry's active strap
    /// once the store opens (`adoptActiveDeviceId`). This read used the hardcoded one, so after a
    /// remove+re-add — which mints a fresh "whoop-<uuid>" that the Collector writes today's raw under —
    /// the CSV exported the legacy id's streams rather than the strap being worn, silently, in the file
    /// people attach to bug reports. That is #814 on the diagnostic path, and the Android twin of it.
    ///
    /// Read on the MainActor before the Task hop, as `LiveSessionRunner` does, rather than reaching into
    /// the actor-isolated repo from inside the task.
    func exportRawSensorCSV(repo: Repository) {
        rawCsvBusy = true
        let strapId = repo.deviceId
        Task {
            let since = Date().timeIntervalSince1970 - 24 * 60 * 60
            guard let store = await repo.storeHandle() else {
                await MainActor.run {
                    rawCsvBusy = false
                    alertTitle = String(localized: "Export failed")
                    alertMessage = String(localized: "Couldn't open the local store.")
                    showAlert = true
                }
                return
            }
            do {
                let url = try await store.exportRawCSV(deviceId: strapId, since: since)
                await MainActor.run {
                    rawCsvBusy = false
                    lastRawCsvURL = url
                    #if os(macOS)
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.commaSeparatedText]
                    panel.nameFieldStringValue = url.lastPathComponent
                    panel.canCreateDirectories = true
                    guard panel.runModal() == .OK, let dest = panel.url else { return }
                    let fm = FileManager.default
                    do {
                        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                        try fm.copyItem(at: url, to: dest)
                    } catch {
                        alertTitle = String(localized: "Export failed")
                        alertMessage = error.localizedDescription
                        showAlert = true
                    }
                    #else
                    FileExport.exportFile(at: url)
                    #endif
                }
            } catch {
                await MainActor.run {
                    rawCsvBusy = false
                    alertTitle = String(localized: "Export failed")
                    alertMessage = error.localizedDescription
                    showAlert = true
                }
            }
        }
    }

    func runExport(repo: Repository) {
        busy = true
        Task {
            let result = await DataBackup.runExport(checkpoint: { await repo.checkpointForBackup() })
            handleBackup(result)
        }
    }

    func runImport(allowOversize: Bool = false) {
        busy = true
        Task {
            let result = await DataBackup.runImport(allowOversize: allowOversize)
            handleBackup(result)
        }
    }

    func runCsvExport(repo: Repository) {
        busy = true
        Task {
            let result = await CsvExport.run(repo: repo)
            busy = false
            switch result {
            case .cancelled:
                return
            case .exported(let url):
                alertTitle = String(localized: "CSV exported")
                alertMessage = String(localized: "Saved to \(url.lastPathComponent). The zip re-imports into MOVA (Data Sources → WHOOP Export) on any Mac, iPhone, or Android device.")
                showAlert = true
            case .failure(let message):
                alertTitle = String(localized: "Export problem")
                alertMessage = message
                showAlert = true
            }
        }
    }

    private func handleBackup(_ result: DataBackup.BackupResult) {
        busy = false
        switch result {
        case .cancelled:
            return
        case .exported(let url):
            alertTitle = String(localized: "Backup exported")
            alertMessage = String(localized: "Saved to \(url.lastPathComponent). Copy this file to your other \(Platform.deviceNoun) and use Import there to restore everything.")
            showAlert = true
        case .exportedOversize(let url, let bytes, let limit):
            // #1807: the file is written and worth keeping — say so first, then say what restoring it
            // will ask for. The old behaviour said nothing here and refused at restore, which is the
            // one moment the original is already gone.
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            alertTitle = String(localized: "Backup exported")
            alertMessage = String(localized: "Saved to \(url.lastPathComponent). Your database is \(size), over the \(cap) MOVA restores without asking — the backup is complete and valid, and restoring it will ask you to confirm once.")
            showAlert = true
        case .restoreTooLarge(let name, let limit):
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            oversizeMessage = String(localized: "\(name) is larger than the \(cap) MOVA restores without asking. That limit guards against a malicious archive expanding to fill this \(Platform.deviceNoun) — a backup you exported yourself is not that. Restoring it needs the space the database will take. You'll be asked to choose the file again.")
            showOversizeConfirm = true
        case .imported:
            alertTitle = String(localized: "Backup imported")
            alertMessage = String(localized: "Your data has been restored. Quit and reopen MOVA for it to take effect.")
            showAlert = true
        case .failure(let message):
            alertTitle = String(localized: "Backup problem")
            alertMessage = message
            showAlert = true
        }
    }
}

extension LiveState {
    /// What the strap connection means for the wearer, and what to do next.
    var strapStatusDetail: String {
        // encryptedBond, not bonded — see LiveState.connectionStatusLabel. Saying "is paired" for a
        // live-HR-only link contradicts both LiveView's pill and the buzz/alarm rows on this same screen,
        // which correctly refuse and explain that they need the full encrypted bond.
        //
        // A live-HR link falls through to the pairing hint when one is set, and otherwise to "Finishing
        // the secure pairing handshake…", which is accurate HERE because this platform still retries the
        // CLIENT_HELLO on every connect. The #1635 suppression is now ported here too, so once it latches
        // nothing is finishing any more and the old fall-through would describe a handshake that is no
        // longer being attempted. The `bonded && connected` arm below is that fix, matching the Android
        // twin (`SettingsLogic.strapStatusLine`).
        if encryptedBond && connected {
            return String(localized: "Your strap is paired and sending data. Open Live for a real-time heart rate.")
        }
        // An actionable hint outranks the generic arm: the suppression hint names the one action that
        // restores the handshake, which "not fully paired" alone does not.
        if connected, let hint = pairingHint { return hint }
        // Live HR over the UNBONDED standard profile (#69). True whenever the handshake is suppressed or
        // simply has not landed, and the honest description either way.
        if bonded && connected {
            return String(localized: "Live heart rate is streaming, but your strap is not fully paired. The encrypted pairing is what carries motion, skin temperature, SpO₂ and respiratory rate — without it, sleep is staged from heart rate alone. Buzz, alarms and history sync need it too.")
        }
        if connected { return String(localized: "Connected. Finishing the secure pairing handshake…") }
        if bonded { return String(localized: "Previously paired but not currently connected. Re-scan to reconnect.") }
        return String(localized: "No strap connected. Put your WHOOP nearby and tap Re-scan to pair.")
    }
}

// MARK: - Preview

#if DEBUG
#Preview("Settings") {
    let model = AppModel()
    model.live.bonded = true
    model.live.connected = true
    model.live.batteryPct = 64
    return SettingsView()
        .environmentObject(model)
        .environmentObject(model.live)
        .environmentObject(model.profile)
        // iPhone-width (402pt) so the narrow Backup row stays in the preview's blast radius —
        // at 720 the three-up button row had slack and the truncation regression slipped through. (#188)
        .frame(width: 402, height: 900)
        .background(StrandPalette.surfaceBase)
        .preferredColorScheme(.dark)
}
#endif

// MARK: - Custom accent colour bridge

extension Color {
    /// sRGB hex (`#RRGGBB`) for persisting a `ColorPicker` selection into `AccentColor.customHexKey`.
    /// Falls back to nil if the colour can't resolve to sRGB (the caller then keeps the default).
    var movaAccentHex: String? {
        #if os(iOS)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        #elseif os(macOS)
        guard let ns = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = ns.redComponent, g = ns.greenComponent, b = ns.blueComponent
        #endif
        return String(format: "#%02X%02X%02X",
                      Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}
