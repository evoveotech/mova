import Foundation
import StrandAnalytics

/// Opt-in switches for power-user features (WHOOP 5.0/MG-specific and general),
/// persisted in UserDefaults and bound from Settings / Data Sources / Today.
enum PuffinFlags {
    /// Opt-in "SpO₂ strap estimate" display (#103, extended to Oura by queue 11a): surfaces a nightly
    /// candidate SpO₂ mean in the Blood Oxygen tile/card, labelled "strap estimate (unverified)". The
    /// transform is device-conditional (`IntelligenceEngine`):
    ///  - **WHOOP 5/MG**: the `spo2_candidate_82` V18Aux byte (70–100 range). An 8-night independent
    ///    validation tracked it at corr +0.99 against the WHOOP app, but two nights on the original #103
    ///    device moved OPPOSITE — device/firmware variance unresolved.
    ///  - **Oura**: `min(sample, 100)` applied per-sample to the ring's own decoded `0x6F` SpO2, then
    ///    averaged (`AnalyticsEngine.nightlySpo2CeilingMean`) — the raw wire mean has a documented
    ///    positive bias (OURA_PROTOCOL.md §6.5.0), so ceiling@100 is queue 11a's starting transform,
    ///    round-matching the Oura app's own displayed SpO2 on 3/3 full-tier nights measured so far
    ///    (2026-08-22).
    /// Neither candidate is a validated calibration. Per the derived-biosignal rule (CLAUDE.md), both ship
    /// behind this one default-off toggle, never as the default `spo2Pct` and never feeding a downstream
    /// gate.
    ///
    /// Display-only: writes nothing to the strap. The engine writes the resolved mean to metricSeries as
    /// "spo2_candidate" under the "-mova" computed device ID; the UI reads it only while this toggle is
    /// ON. Mirrors the Android `MovaPrefs.KEY_SPO2_CANDIDATE_DISPLAY`.
    static let spo2CandidateDisplayKey = "movaSpo2CandidateDisplay"

    static var spo2CandidateDisplayEnabled: Bool { UserDefaults.standard.bool(forKey: spo2CandidateDisplayKey) }

    /// Opt-in "Personal daytime-stress baseline" (#463): score TODAY's intraday stress timeline against a
    /// PERSONAL cross-day rolling baseline (Oura-style `.baselineRelative`) instead of the day's own calm
    /// hours (`.dayRelative`, the default). Default OFF — the validated r≈0.6 HR-only margin is so far
    /// SINGLE-SUBJECT (see `DaytimeStress.baselineRelativeHighMarginBPM`), so this stays a chooseable lens,
    /// not a silent default, until it is validated on more subjects. When OFF, `StressView` /
    /// `StressScreen` pass no mode and the read is byte-identical to before. Mirrors the Android
    /// `MovaPrefs.KEY_STRESS_PERSONAL_BASELINE`.
    static let stressPersonalBaselineKey = "movaStressPersonalBaseline"

    static var stressPersonalBaselineEnabled: Bool { UserDefaults.standard.bool(forKey: stressPersonalBaselineKey) }

    /// Opt-in "Banister Effort" (#1545): score Effort with Banister's EXPONENTIAL TRIMP instead of the
    /// default Edwards 5-zone summation.
    ///
    /// Edwards is time-in-zone and pays **nothing** below 50% HRR. A reporter's weightlifting session
    /// scored 1.7 while a walk scored higher — working that number backwards gives a TRIMP of about 1,
    /// i.e. the model saw essentially no time above the floor for the whole session. An hour held at 45%
    /// HRR scores 0.00 under Edwards and about 43 under Banister; that is the difference between
    /// under-rating intermittent work and not seeing it at all.
    ///
    /// Default OFF, and it must stay a choice rather than become the default: it re-scores every day in
    /// the window against a different recipe, so flipping it silently would move a headline metric's
    /// whole history. Each method maps a theoretical maximum day to exactly 100 via its own log
    /// denominator (`StrainScorer.logMapDenominator`), so the two are on the same axis and switching does
    /// not rescale the axis under the user. Mirrors the Android `MovaPrefs.KEY_BANISTER_EFFORT`.
    static let banisterEffortKey = "movaBanisterEffort"

    static var banisterEffortEnabled: Bool { UserDefaults.standard.bool(forKey: banisterEffortKey) }

    /// The TRIMP recipe every Effort computation on this device should use.
    static var effortMethod: StrainScorer.Method { banisterEffortEnabled ? .banister : .edwards }

    /// Opt-in "Continuous HRV capture": hold the dense realtime HR stream armed even with no Live screen
    /// open, so the strap banks beat-to-beat R-R intervals 24/7 for far better overnight HRV/recovery/
    /// sleep (vs the sparse history offload). Uses more battery (continuous HR streaming). Default OFF;
    /// applied on launch + each (re)bond and driven by `BLEManager.setKeepRealtimeForData(_:)`. Mirrors
    /// the Android `MovaPrefs.KEY_CONTINUOUS_HRV`. Works on WHOOP 4 and 5/MG (both emit 0x2A37 R-R).
    static let keepRealtimeForDataKey = "movaContinuousHrv"

    static var keepRealtimeForDataEnabled: Bool { UserDefaults.standard.bool(forKey: keepRealtimeForDataKey) }

    /// Opt-in "Overnight only" refinement of Continuous HRV capture (#927): arm the dense realtime stream
    /// only inside the nightly window (the reused quiet-hours window convention: minutes since local
    /// midnight, wrap-aware, 22:00 to 07:00 by default) instead of 24/7, roughly halving the battery
    /// cost. Composed with the base toggle so existing users need no migration: base on + this off reads
    /// ALWAYS (the pre-#927 behaviour). Defaults ON for fresh installs, OFF once Continuous HRV has been
    /// used (#1008) — see below. Read by BLEManager at EVERY arm site (re-derived at
    /// arm time, never precomputed; see ContinuousHrvSchedule). Mirrors the Android
    /// `MovaPrefs.KEY_CONTINUOUS_HRV_OVERNIGHT`.
    static let continuousHrvOvernightOnlyKey = "movaContinuousHrvOvernightOnly"

    /// Defaults to ON for anyone who has never touched Continuous HRV, and to OFF for anyone who has
    /// (#1008). WHOOP publishes no daytime HRV figure at all — its reading is an overnight one — so a
    /// 24/7 stream has no official-app analogue, and overnight-only roughly halves the battery cost.
    /// Making the cheaper, WHOOP-comparable behaviour the default is the point; the expensive one stays
    /// a deliberate choice.
    ///
    /// `UserDefaults.bool(forKey:)` cannot express this on its own: it returns `false` for a missing key,
    /// which is indistinguishable from an explicit off. The unset case is therefore resolved from whether
    /// `keepRealtimeForDataKey` exists, rather than by writing a migration — the only thing that must not
    /// happen is silently narrowing capture for someone already relying on it. Twin of the Android
    /// `MovaPrefs.continuousHrvOvernight`.
    static var continuousHrvOvernightOnlyEnabled: Bool {
        UserDefaults.standard.object(forKey: continuousHrvOvernightOnlyKey) as? Bool ?? true
    }

    /// One-time migration for the #1008 default flip. Called once at launch, BEFORE anything reads the
    /// setting, and before the user can reach the toggle.
    ///
    /// The default moved from OFF to ON, so an install that predates the change has to be pinned to OFF
    /// explicitly or it would be silently narrowed to overnight-only capture — removing daytime data the
    /// user opted in for. "Predates the change" is read as "has ever toggled Continuous HRV", i.e. the
    /// base key exists.
    ///
    /// Deciding this at READ time instead does not work, and the way it fails is worth recording: the
    /// discriminator would be the base key, which the user's own opt-in creates — so a fresh install
    /// would default to ON and then flip to OFF the moment they enabled Continuous HRV, the exact
    /// opposite of the intent.
    ///
    /// A `@AppStorage` `onChange` hook cannot substitute for this either: `@AppStorage` writes the value
    /// BEFORE the handler runs, so by then a first-ever toggle is indistinguishable from any other.
    ///
    /// Idempotent: writes only when the overnight key is absent and the base key is present.
    /// Twin of the Android `MovaPrefs.migrateContinuousHrvOvernightDefault`.
    static func migrateContinuousHrvOvernightDefault() {
        let defaults = UserDefaults.standard
        guard shouldPinLegacyOvernightDefault(
            hasOvernightChoice: defaults.object(forKey: continuousHrvOvernightOnlyKey) != nil,
            hasUsedContinuousHrv: defaults.object(forKey: keepRealtimeForDataKey) != nil) else { return }
        defaults.set(false, forKey: continuousHrvOvernightOnlyKey)
    }

    /// The migration's decision, lifted out so it is testable without touching `UserDefaults`. Twin of
    /// the Android `MovaPrefs.shouldPinLegacyOvernightDefault`.
    ///
    /// Pin the OLD default only for an install that has used Continuous HRV and never chose an overnight
    /// setting. Everything else is left alone.
    ///
    /// Note what this is NOT keyed on: the READ. An earlier attempt resolved the default at read time
    /// from `hasUsedContinuousHrv`, which the user's own opt-in creates — so a fresh install read ON and
    /// then flipped to OFF the moment Continuous HRV was enabled. Running the decision once at launch is
    /// what makes the answer stable.
    static func shouldPinLegacyOvernightDefault(hasOvernightChoice: Bool,
                                                hasUsedContinuousHrv: Bool) -> Bool {
        !hasOvernightChoice && hasUsedContinuousHrv
    }

    // MARK: - Power saving (#477), parity with Android MovaPrefs

    /// "Power saving" master: battery-adaptive strap-sync cadence. Default off. */
    static let powerSavingKey = "movaPowerSaving"
    static var powerSavingEnabled: Bool { UserDefaults.standard.bool(forKey: powerSavingKey) }

    /// "Low refresh": a sub-option of Power saving (only meaningful while that master is on). Stretches
    /// the periodic history offload to hourly at ANY strap charge, instead of only while the battery is
    /// low. Default off. Cadence only — no data is lost (the strap banks to flash and trims on our ack).
    static let lowRefreshKey = "movaLowRefresh"
    static var lowRefreshEnabled: Bool { UserDefaults.standard.bool(forKey: lowRefreshKey) }

    /// Battery-% threshold for power saving (10–30). Default 20 (0 in the store means "unset" → 20).
    static let powerSavingBatteryPctKey = "movaPowerSavingBatteryPct"
    static var powerSavingBatteryPct: Int {
        let v = UserDefaults.standard.integer(forKey: powerSavingBatteryPctKey)
        return v == 0 ? 20 : v
    }

    /// "Pause HRV capture under Low Power Mode" — a sub-option of power saving, default ON when the master
    /// is on. Stored inverted (`…Disabled`) so the default-true reads correctly from a zero-value store.
    static let pauseHrvDisabledKey = "movaPowerSavingPauseHrvDisabled"
    static var pauseHrvOnPowerSaveEnabled: Bool { !UserDefaults.standard.bool(forKey: pauseHrvDisabledKey) }

    /// "Sleep staging (V2)": re-stage each detected night with `SleepStagerV2` — a transparent
    /// cardiorespiratory recipe (reimplemented from contributor PR #600) — instead of the older V1 stager.
    /// Pure analysis switch: it changes ONLY which staging engine runs over an already-detected sleep window;
    /// sleep DETECTION, scoring and the V1 path are all untouched. Model-agnostic (WHOOP 4 and 5). **Default
    /// ON**: V2 was promoted to the default staging engine after a 44-subject cross-subject benchmark (AAUWSS
    /// + Walch sleep-accel, leave-one-subject-out) showed V2 strictly dominates V1 (kappa 0.35 vs 0.03, deep
    /// recall 55 % vs 1 %) — the multi-subject validation this recipe originally lacked. V1 remains available.
    /// Read at the staging call site (Repository). Mirrors the Android `PuffinFlags.KEY_SLEEP_STAGER_V2`.
    /// The stored key literal is pinned for existing installs.
    static let sleepStagerV2Key = "movaExperimentalSleepV2"
    /// Upstream's name for `sleepStagerV2Key`; the Neo iPhone pages were written against it.
    static let experimentalSleepV2Key = sleepStagerV2Key

    /// Default ON when the key is unset (mirrors the Android `getBoolean(KEY, true)`): a `bool(forKey:)` alone
    /// reads a missing key as false, so an absent preference must resolve to the promoted V2 default explicitly.
    static var sleepStagerV2Enabled: Bool {
        UserDefaults.standard.object(forKey: sleepStagerV2Key) == nil
            ? true
            : UserDefaults.standard.bool(forKey: sleepStagerV2Key)
    }

    /// Opt-in "HR-from-PPG sub-lag interpolation" (default off): the v26 optical-PPG gap-fill HR estimator
    /// (`PpgHr`) refines its integer autocorrelation lag with a parabolic (Variant A) interpolation of the
    /// ACF peak, removing the ~±8 bpm lag-quantization near a high HR. Pure opt-in research variant: default
    /// OFF is byte-identical to the integer-lag estimate, and it only ever fills seconds the strap never
    /// reported an HR for (it NEVER overrides a WHOOP-stored HR). The pure `PpgHr` package cannot read prefs,
    /// so the app-layer call site (the Backfiller / archive replay) reads this flag and threads it into the
    /// estimator. Mirrors the Android `PuffinFlags.KEY_PPG_HR_SUBLAG_INTERP`.
    static let ppgHrSubLagInterpKey = "movaPpgHrSubLagInterp"

    static var ppgHrSubLagInterpEnabled: Bool { UserDefaults.standard.bool(forKey: ppgHrSubLagInterpKey) }

    /// Opt-in "Auto-detect workouts": after a sync / on Today appear, scan the last day or two of HR for a
    /// SUSTAINED-ELEVATED window (resting HR + 30 bpm held ≥ 12 min) that doesn't overlap a saved workout,
    /// and surface ONE dismissible Today card offering to save it as a manual-style workout. Pure read +
    /// suggestion: nothing is ever created without the user tapping Save, and turning this OFF stops all
    /// detection and hides the card. Default OFF. Mirrors the Android `MovaPrefs.KEY_AUTO_DETECT_WORKOUTS`.
    static let autoDetectWorkoutsKey = "movaAutoDetectWorkouts"

    static var autoDetectWorkoutsEnabled: Bool { UserDefaults.standard.bool(forKey: autoDetectWorkoutsKey) }

    /// Auto-workout handling mode (spec 023). OFF = no detection; REVIEW = eligible bouts sit on the
    /// Workouts "Last 24 hours" shelf until the user saves or dismisses them (nothing pops up, nothing
    /// writes itself); AUTO = confident, unambiguous bouts are written silently, the rest still land on
    /// the review shelf. Stored as an Int because three states can't ride the legacy Bool; when this key
    /// is absent the legacy opt-in maps to REVIEW — never AUTO, because silent writes need a fresh,
    /// explicit consent (and its timestamp). Android twin: `MovaPrefs.autoWorkoutMode`.
    static let autoWorkoutModeKey = "movaAutoWorkoutMode"

    /// Epoch seconds of the most recent switch INTO Auto — the consent boundary. Only bouts that STARTED
    /// at/after this may auto-save; earlier ones can only ever reach the review shelf.
    static let autoWorkoutAutoSinceKey = "movaAutoWorkoutAutoSince"

    enum AutoWorkoutMode: Int, CaseIterable {
        case off = 0, review = 1, auto = 2
    }

    static var autoWorkoutMode: AutoWorkoutMode {
        if let raw = UserDefaults.standard.object(forKey: autoWorkoutModeKey) as? Int,
           let mode = AutoWorkoutMode(rawValue: raw) { return mode }
        return autoDetectWorkoutsEnabled ? .review : .off
    }

    static var autoWorkoutAutoSinceSec: Int {
        UserDefaults.standard.integer(forKey: autoWorkoutAutoSinceKey)
    }

    static func setAutoWorkoutMode(_ mode: AutoWorkoutMode,
                                   now: Int = Int(Date().timeIntervalSince1970)) {
        UserDefaults.standard.set(mode.rawValue, forKey: autoWorkoutModeKey)
        // Keep the legacy Bool in lockstep so every older consumer (the .movabak whitelist, a stale
        // paired build, the Neo settings "enabled" count) sees the same truth: anything but OFF is ON.
        UserDefaults.standard.set(mode != .off, forKey: autoDetectWorkoutsKey)
        if mode == .auto { UserDefaults.standard.set(now, forKey: autoWorkoutAutoSinceKey) }
    }

    /// "Journal reminder" (#627). When ON, Today shows a persistent journal widget (a last-7-days
    /// completion strip that taps through to the journal) and nudges when today isn't logged yet.
    /// Default ON — gates both the widget and (on Android) the morning sleep sheet. Mirrors the Android
    /// `MovaPrefs.KEY_JOURNAL_REMINDER_ENABLED`. Default-true, so a bare `bool(forKey:)` can't be used to
    /// read it (that defaults false); read it through @AppStorage(...) = true or `object(forKey:)`.
    static let journalReminderKey = "movaJournalReminder"

    static var journalReminderEnabled: Bool {
        UserDefaults.standard.object(forKey: journalReminderKey) as? Bool ?? true
    }

    /// Opt-in "Motion-aware wake refinement" (default OFF, #364 "Proposal 2" follow-up): a post-pass
    /// (`WakeMotionRefinement`) over the already-staged hypnogram that reclassifies a scored WAKE segment
    /// to `light` when its per-minute step-tick cadence shows no locomotion AND its per-minute gravity
    /// posture stays stable outside a minority of isolated "turn-over" burst minutes (which are kept as
    /// wake). Targets the HR-led wake call misreading a hot-but-still/atonic stretch as an awakening — a
    /// real anonymized night scored 194 min wake from single-minute turn-over bursts with zero walking
    /// cadence between them. Self-gates on the OBSERVED gravity + step-sample density (never on strap
    /// family/model, per #345): a WHOOP 4.0 night (sparse gravity, no step stream at all) fails the gate
    /// and is left untouched every time; a WHOOP 5.0/MG night, which streams both densely, is the expected
    /// beneficiary. Pure analysis switch — it only ever SHRINKS an already-scored wake segment, never
    /// invents wake time; detection and the V1/V2 staging engines are untouched either way. Read at the
    /// staging call sites (`Repository.restageFromRaw`, `IntelligenceEngine`, threaded through
    /// `AnalyticsEngine.analyzeDay`). Mirrors the Android `PuffinFlags.KEY_MOTION_AWARE_WAKE`.
    static let motionAwareWakeKey = "movaMotionAwareWake"

    static var motionAwareWakeEnabled: Bool { UserDefaults.standard.bool(forKey: motionAwareWakeKey) }

    /// Opt-in "WHOOP MG ECG": unlock the gated, user-initiated ECG ("Labrador") probe that
    /// asks an MG strap to start its ECG subsystem. Default OFF, and OFF is not merely the default — with
    /// this key false the four ECG opcodes are dropped by the BLEManager allowlist, so no ECG byte can
    /// reach a strap on a normal install. Additionally gated on a POSITIVELY identified MG
    /// (`Whoop5Variant.mg`): a plain 5.0 has no electrodes and a 4.0 has neither the hardware nor the
    /// transport. Every send is still user-initiated and confirmation-gated at the call site.
}
