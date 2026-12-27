import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA settings: Units and language

struct SettingsUnitsPage: View {
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(AppLanguage.storageKey) private var appLanguageRaw = AppLanguage.system.rawValue
    @AppStorage(ClockFormatPreference.defaultsKey) private var clockFormatRaw = ClockFormatPreference.system.rawValue

    var body: some View {
        SettingsPage(settingsText("Units and language")) {
            NeoSectionTitle("Units")
            SettingsRows {
                SettingsPick(title: settingsText("Body measurements"),
                             options: [(UnitSystem.metric.rawValue, settingsText("Metric")),
                                       (UnitSystem.imperial.rawValue, settingsText("Imperial"))],
                             selection: $unitSystemRaw)
                SettingsPick(title: settingsText("Exercise distance & pace"),
                             options: [(UnitSystem.metric.rawValue, settingsText("Kilometres")),
                                       (UnitSystem.imperial.rawValue, settingsText("Miles"))],
                             selection: distance)
                SettingsPick(title: settingsText("Temperature"),
                             options: [("", settingsText("Follow body")), (TemperatureUnit.celsius.rawValue, "°C"),
                                       (TemperatureUnit.fahrenheit.rawValue, "°F")],
                             selection: $temperatureRaw)
                SettingsPick(title: settingsText("Skin temperature"),
                             note: settingsText("A night that only measured one of the two shows that one."),
                             options: [("", settingsText("Temperature")),
                                       (SkinTempDisplay.Kind.deviation.rawValue, settingsText("vs baseline"))],
                             selection: $skinTempDisplayRaw)
                SettingsPick(title: settingsText("Effort scale"),
                             note: settingsText("MOVA's own 0 to 100, or WHOOP's 0 to 21."),
                             options: [(EffortScale.hundred.rawValue, settingsText("0-100")),
                                       (EffortScale.whoop.rawValue, settingsText("0-21"))],
                             selection: $effortScaleRaw)
            }
            SettingsNote(settingsText("Choose body measurements and exercise distance separately. Your data is always stored the same way; these settings only change its display."))
            NeoSectionTitle("Language and clock")
            SettingsRows {
                SettingsPick(title: settingsText("Language"),
                             note: settingsText("Language changes take effect after you reopen MOVA."),
                             options: AppLanguage.allCases.map {
                                 ($0.rawValue, $0 == .system ? settingsText("System default") : $0.autonym)
                             }, selection: $appLanguageRaw)
                    .onChange(of: appLanguageRaw) { _, raw in AppLanguage.apply(raw) }
                SettingsPick(title: settingsText("Clock"),
                             options: [(ClockFormatPreference.system.rawValue, settingsText("System default")),
                                       (ClockFormatPreference.twelveHour.rawValue, settingsText("12-hour")),
                                       (ClockFormatPreference.twentyFourHour.rawValue, settingsText("24-hour"))],
                             selection: $clockFormatRaw)
                    // The resolved clock is remembered, so the change has to clear it to show at once (#1829).
                    .onChange(of: clockFormatRaw) { _, _ in AppClock.invalidate() }
            }
        }
    }

    /// Unset follows the body choice; picking either one pins it.
    private var distance: Binding<String> {
        Binding(get: {
            UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                      override: distanceSystemRaw).rawValue
        }, set: { distanceSystemRaw = $0 })
    }
}

// MARK: - MOVA settings: Lock Screen and reminders

struct SettingsLockScreenPage: View {
    @AppStorage(UnitPrefs.liveActivityKey) private var liveActivityEnabled = true
    @AppStorage(UnitPrefs.liftLiveActivityKey) private var liftLiveActivityEnabled = true
    @AppStorage(UnitPrefs.syncLiveActivityKey) private var syncLiveActivityEnabled = true
    @AppStorage(PuffinFlags.journalReminderKey) private var journalReminderEnabled = true

    var body: some View {
        SettingsPage(settingsText("Lock Screen and reminders")) {
            NeoSectionTitle("Lock Screen")
            SettingsRows {
                SettingsSwitch(title: settingsText("Live heart rate"),
                               note: settingsText("While the strap is connected."),
                               isOn: $liveActivityEnabled, hue: .warm)
                SettingsSwitch(title: settingsText("Lift Log session"),
                               note: settingsText("Your set, rest and heart rate, and the Lock Screen light-up on a double-tap."),
                               isOn: $liftLiveActivityEnabled, hue: .warm)
                SettingsSwitch(title: settingsText("Strap sync"),
                               note: settingsText("Progress while MOVA pulls history from the strap."),
                               isOn: $syncLiveActivityEnabled, hue: .warm)
            }
            SettingsNote(settingsText("Shown on the Lock Screen and in the Dynamic Island. A switch only hides one: MOVA still measures and records everything."))
            NeoSectionTitle("Reminders")
            SettingsRows {
                SettingsSwitch(title: settingsText("Journal reminder"),
                               note: settingsText("Show a Today card reminding you to log your journal"),
                               isOn: $journalReminderEnabled, hue: .warm)
            }
        }
    }
}

// MARK: - MOVA settings: Extras

struct SettingsExtrasPage: View {
    @AppStorage(HydrationStore.enabledKey) private var hydrationEnabled = false
    // Spec 023: the auto-detect row is a tri-state `SettingsPick` bound through
    // `PuffinFlags.autoWorkoutMode` (legacy Bool kept in lockstep by setAutoWorkoutMode).
    @AppStorage("workoutKeepScreenOn") private var workoutKeepScreenOn = false
    @AppStorage("mova.coachEnabled") private var coachEnabled = true
    @AppStorage(LiveSessionPrefs.enabledKey) private var liveSessionsEnabled = true
    @AppStorage("mova.liquidTodayEnabled") private var liquidTodayEnabled = true
    /// Opt-in header weather+place readout — the only Today surface that touches the network.
    @AppStorage(HeaderWeather.enabledKey) private var todayHeaderWeather = false

    var body: some View {
        SettingsPage(settingsText("Extras")) {
            NeoSectionTitle("Trackers")
            SettingsRows {
                SettingsSwitch(title: settingsText("Hydration tracking"),
                               note: [settingsText("Adds a fluid log and an effort-adjusted daily goal. Log a sip, cup or bottle to fill your progress ring. Data stays on this device."),
                                      settingsText("Also imports water from Apple Health when connected and allowed to read water data. Drinks logged in MOVA are not written to Apple Health.")]
                                   .joined(separator: "\n\n"),
                               isOn: $hydrationEnabled, hue: .effort)
            }
            // Spec 023: tri-state — Off / review shelf / Auto-save. Written through
            // `PuffinFlags.setAutoWorkoutMode`, which stamps the Auto-consent timestamp and keeps
            // the legacy Bool in lockstep. Pills + note follow the Theme row in SettingsLook:
            // a SettingsPick capsule cannot hold labels this long next to an explanatory note.
            NeoSectionTitle("Auto-detect workouts")
            SettingsPills(label: settingsText("Auto-detect workouts"),
                          options: [(0, settingsText("Off")),
                                    (1, settingsText("Review")),
                                    (2, settingsText("MOVA saves"))],
                          selection: Binding(
                            get: { PuffinFlags.autoWorkoutMode.rawValue },
                            set: { PuffinFlags.setAutoWorkoutMode(
                                PuffinFlags.AutoWorkoutMode(rawValue: $0) ?? .off) }))
            SettingsNote(settingsText("After a sync, MOVA looks over your recent heart rate for sustained raised activity and can add eligible bouts to Workouts → Last 24 hours, where each stays saveable for 24 hours after it ends. Nothing pops up and nothing is saved until you choose it — unless you let MOVA save confident workouts itself (those carry the MOVA badge, and anything unsure still waits in the shelf). Turning this off stops detection but keeps your existing workout history. On \(Platform.deviceNounPhrase) only."))
            NeoSectionTitle("During a workout")
            SettingsRows {
                SettingsSwitch(title: settingsText("Keep screen on during a workout"),
                               note: settingsText("Holds the screen awake while you're recording a workout, so your live heart rate stays visible without the device dimming. Only applies during a recording. The screen sleeps normally the rest of the time. Leaving it on does use a bit more battery, and means your unlocked screen stays visible for the whole workout, so flip it off if that's a concern."),
                               isOn: $workoutKeepScreenOn, hue: .effort)
                SettingsSwitch(title: settingsText("Live Sessions"),
                               note: settingsText("A one-tap guarded workout: the strap watches your heart rate against a band gated on today's Charge, and only ever buzzes to correct course. Silence means you're on track."),
                               isOn: $liveSessionsEnabled, hue: .effort)
            }
            NeoSectionTitle("Coach and Today")
            SettingsRows {
                SettingsSwitch(title: settingsText("AI Coach"),
                               note: settingsText("Off removes the Coach tab and its card on Today, stops the daily brief and takes down the last one. Your saved key is kept."),
                               isOn: $coachEnabled, hue: .effort)
                    // The last brief stays on the widget and in Notification Centre unless it is taken down here.
                    .onChange(of: coachEnabled) { _, on in CoachBriefScheduler.applyMasterSwitch(on) }
                SettingsSwitch(title: "Liquid Today",
                               note: settingsText("Replaces the Today tab with the redesigned dashboard. Turn it off any time to return to the classic dashboard. Reads the same live data from your strap."),
                               isOn: $liquidTodayEnabled, hue: .effort)
                SettingsSwitch(title: settingsText("Today weather & place"),
                               note: settingsText("Rotates local weather and your city into the Today header, a few seconds each. MOVA asks for location the first time; your approximate coordinates are sent only to Open-Meteo to fetch the forecast — nothing else uses them."),
                               isOn: $todayHeaderWeather, hue: .effort)
            }
        }
    }
}

// MARK: - MOVA settings: Scores and HRV

struct SettingsScoresPage: View {
    let model: AppModel
    @StateObject private var data = SettingsDataActions()
    @State private var askRecalibrate = false

    @AppStorage(PuffinFlags.banisterEffortKey) private var banisterEffortEnabled = false
    @AppStorage(PuffinFlags.keepRealtimeForDataKey) private var continuousHrvEnabled = false
    // The default must match `PuffinFlags.continuousHrvOvernightOnlyEnabled`, or a fresh install shows
    // off while the strap is really on the overnight schedule (#1008).
    @AppStorage(PuffinFlags.continuousHrvOvernightOnlyKey) private var continuousHrvOvernightOnly = true
    @AppStorage(UnitPrefs.hrvWindowKey) private var hrvWindowRaw = HrvWindow.whole.rawValue
    @AppStorage(PuffinFlags.experimentalSleepV2Key) private var experimentalSleepV2Enabled = true
    @AppStorage(PuffinFlags.motionAwareWakeKey) private var motionAwareWakeEnabled = false
    @AppStorage(PuffinFlags.spo2CandidateDisplayKey) private var spo2CandidateDisplayEnabled = false
    @AppStorage(AppModel.ouraAllDayLiveHRKey) private var ouraAllDayLiveHREnabled = false
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue

    private var isOura: Bool { model.repo.activeDeviceIsOura }

    var body: some View {
        SettingsPage(settingsText("Scores and HRV")) {
            NeoSectionTitle("Charge")
            recalibrate
            NeoSectionTitle("HRV")
            hrv
            NeoSectionTitle("Effort")
            SettingsRows {
                SettingsSwitch(title: settingsText("Effort: exponential intensity scale"),
                               note: settingsText("Scores Effort on an exponential intensity curve (Banister TRIMP) instead of the default heart-rate zones (Edwards). The default earns nothing below half of your heart-rate reserve, so an hour of lifting, where hard sets average out against the rests, can score close to zero. The exponential curve has no floor and weights short, hard efforts far more heavily. Re-scores your history, and both scales reach the same maximum. Off by default."),
                               isOn: $banisterEffortEnabled, hue: .breath)
                    .onChange(of: banisterEffortEnabled) { _, _ in rescore() }
            }
            SettingsNote(settingsText("The 0-100 or 0-21 scale is in Units and language."))
            NeoSectionTitle("Sleep staging")
            sleep
            if selectedWhoopModelRaw == WhoopModel.whoop5mg.rawValue || isOura {
                NeoSectionTitle("Blood Oxygen")
                oxygen
            }
            if isOura {
                NeoSectionTitle("Oura ring")
                oura
            }
        }
        .confirmationDialog("Recalibrate your Charge baseline?", isPresented: $askRecalibrate, titleVisibility: .visible) {
            Button("Recalibrate") { data.recalibrateCharge(model: model) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This restarts the roughly 4-night build-up for Charge and your HRV baseline. Your history stays. Use it if a bad first week, like wearing it while sick, set your baseline off.")
        }
        .modifier(SettingsDataAlerts(data: data))
    }

    /// These settings change stored scores, so the days are scored again at once instead of on the next pass.
    private func rescore() {
        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
    }

    private var recalibrate: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SettingsWords(title: settingsText("Your baseline"),
                          note: settingsText("Your Charge score learns a personal baseline from your heart-rate variability, resting heart rate and more over time. If a bad first week set it off, you can re-learn it from tonight. Your history stays."))
            Button("Recalibrate Charge baseline") { askRecalibrate = true }
                .buttonStyle(SettingsButtonStyle(tone: .white))
            SettingsBody(settingsText("Restarts the roughly 4-night build-up for Charge and your HRV baseline from tonight. Use it if a bad first week set your baseline off. Your history stays."))
        }
        .neoBlock(.charge, radius: NeoStyle.heroRadius)
    }

    private var hrv: some View {
        SettingsRows {
            SettingsSwitch(title: settingsText("Continuous HRV capture"),
                           note: settingsText("Keeps the detailed beat-to-beat heart-rate stream running all day and night, not just while a live screen is open, so MOVA captures much more for overnight HRV, recovery and sleep. Uses more battery: your strap streams heart rate continuously while connected."),
                           isOn: $continuousHrvEnabled, hue: .breath)
                .onChange(of: continuousHrvEnabled) { _, on in model.ble.setKeepRealtimeForData(on) }
            if continuousHrvEnabled {
                SettingsSwitch(title: settingsText("Overnight only"),
                               note: settingsText("Runs the continuous HRV stream only during your quiet hours window (22:00–07:00 by default), roughly halving the battery cost. Daytime Stress readings will be sparser. Note: continuous background HRV capture (including daytime naps) is paused outside this window. For on-demand daytime HRV readings (including naps), use the \"Take an HRV reading\" button on the Live screen."),
                               isOn: $continuousHrvOvernightOnly, hue: .breath)
                    .onChange(of: continuousHrvOvernightOnly) { _, _ in
                        model.ble.setKeepRealtimeForData(PuffinFlags.keepRealtimeForDataEnabled)
                    }
            }
            SettingsPick(title: settingsText("HRV window"),
                         note: settingsText("Whole night is MOVA's default measure; Deep sleep pools HRV over slow-wave sleep only, reading lower and matching WHOOP. Switching re-scores your recent nights over the new window and takes effect right away once you have a few nights of data."),
                         options: [(HrvWindow.whole.rawValue, settingsText("Night")),
                                   (HrvWindow.deep.rawValue, settingsText("Deep sleep"))],
                         selection: $hrvWindowRaw)
                .onChange(of: hrvWindowRaw) { _, _ in rescore() }
        }
    }

    private var sleep: some View {
        SettingsRows {
            SettingsSwitch(title: settingsText("Sleep staging (V2)"),
                           note: settingsText("A transparent cardiorespiratory recipe that recovers deep and REM better than the older V1 staging, and is now the default. It only changes how already-detected nights are split into stages (detection and scores are unchanged); turn it off to fall back to V1. Takes effect on the next nights staged."),
                           isOn: $experimentalSleepV2Enabled, hue: .rest)
            SettingsSwitch(title: settingsText("Motion-aware wake refinement"),
                           note: settingsText("Checks each wake block for real signs of getting up, like walking or a change in body position, not just a rise in heart rate. A block with no walking and a steady posture, such as a hot night or a brief turn-over, is folded back into light sleep. A real get-up is left alone. It checks how much motion detail your strap recorded and stays off on a night that is too sparse to trust, mainly on older WHOOP 4.0 firmware. Off by default. Takes effect on the next nights staged."),
                           isOn: $motionAwareWakeEnabled, hue: .rest)
        }
    }

    private var oxygen: some View {
        SettingsRows {
            SettingsSwitch(title: settingsText("Blood Oxygen: strap estimate (WHOOP 5/MG, Oura)"),
                           note: [settingsText("Shows \"strap estimate (unverified)\" in the Blood Oxygen tile when no calibrated import exists. It never feeds recovery or illness scoring."),
                                  settingsText("WHOOP 5.0/MG: the strap sends its own SpO₂ percentage every second. Over 8 nights it tracked the WHOOP app closely (correlation 0.99), but on two nights with the first test device it moved the opposite way, so how far it varies by device and firmware is not settled. WHOOP 4.0 does not send it, so this does nothing there."),
                                  settingsText("Oura: the ring's own reading runs high, over 100% on a fifth to a half of samples on a clean night. This caps each sample at 100% and then averages them. That has matched the Oura app on every full night checked so far, though only a few nights.")]
                               .joined(separator: "\n\n"),
                           isOn: $spo2CandidateDisplayEnabled, hue: .oxygen)
                .onChange(of: spo2CandidateDisplayEnabled) { _, _ in rescore() }
        }
    }

    private var oura: some View {
        SettingsRows {
            SettingsSwitch(title: settingsText("Oura ring: all-day heart rate & HRV"),
                           note: [settingsText("Oura ring only. Keeps your ring measuring heart rate through the day, standing it down only for your night. A WHOOP strap is not affected."),
                                  settingsText("The ring only measures daytime heart rate while MOVA asks it to, and MOVA stops asking once the screen has been off for five minutes. That protects the ring's own sleep tracking at night, but leaves the day blank on the Heart Rate and HRV charts when your phone is in a pocket. With this on, MOVA keeps asking through the day and stops only for your usual night, learned from your sleep history: from an hour before your typical bedtime to an hour after your usual wake."),
                                  settingsText("Costs ring battery, because the ring runs its own optical sensor all day. Until enough nights are learned it behaves as if off. Off by default.")]
                               .joined(separator: "\n\n"),
                           isOn: $ouraAllDayLiveHREnabled, hue: .heart)
        }
    }
}

// MARK: - MOVA settings: Backup and data

struct SettingsBackupPage: View {
    let model: AppModel
    @StateObject private var data = SettingsDataActions()

    var body: some View {
        SettingsPage(settingsText("Backup and data")) {
            backup
            SettingsWarning(title: settingsText("Importing replaces what is here"),
                            text: settingsText("Importing overwrites everything currently on \(Platform.deviceNounPhrase). Your old data is kept in a side file just in case. MOVA needs a relaunch for an import to take effect."),
                            symbol: "arrow.triangle.2.circlepath", hue: .effort)
            SettingsWarning(title: settingsText("The backup file is not locked"),
                            text: settingsText("This is a plain, unencrypted archive. Anyone who gets the file can open it with any zip tool. Store it somewhere you trust."),
                            symbol: "exclamationmark.triangle.fill")
            SettingsRows {
                NavigationLink(value: SettingsGroup.backupSync) {
                    SettingsGoRow(title: settingsText("Backup & Sync to a folder…"),
                                  note: settingsText("Back up to a folder you choose, now or about once a day, and restore from it."),
                                  symbol: "folder", hue: .charge)
                }
                NavigationLink(value: SettingsGroup.storage) {
                    SettingsGoRow(title: settingsText("Storage"),
                                  note: settingsText("Where MOVA's on-device space is going, and a one-tap clean-up."),
                                  symbol: "internaldrive", hue: .rest)
                }
            }
            .buttonStyle(SettingsPressStyle())
            NeoSectionTitle("Spreadsheets")
            spreadsheet
            rawSensors
        }
        .modifier(SettingsDataAlerts(data: data))
    }

    private var backup: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SettingsWords(title: settingsText("Everything in one file"),
                          note: settingsText("Move all your MOVA data to another machine. Export saves everything (history, sleeps, workouts, settings) to a single file you can copy across; import replaces \(Platform.deviceNounPhrase)'s data with a backup."))
            SettingsButtons {
                Button("Export…") { data.runExport(repo: model.repo) }.buttonStyle(SettingsButtonStyle())
                Button("Import…") { data.runImport() }.buttonStyle(SettingsButtonStyle(tone: .white))
            }
            .disabled(data.busy)
            if data.busy { working("Working…") }
        }
        .neoBlock(.charge, radius: NeoStyle.heroRadius)
    }

    private var spreadsheet: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SettingsWords(title: settingsText("Your days as CSV"),
                          note: settingsText("Writes a WHOOP-format zip of your days, sleeps, workouts and journal that re-imports into MOVA on Mac, iPhone, or Android. On-device computed rows are marked APPROXIMATE in its Source column. The full backup stays the lossless restore path."))
            Button("Export CSV…") { data.runCsvExport(repo: model.repo) }
                .buttonStyle(SettingsButtonStyle(tone: .grey))
                .disabled(data.busy)
            if data.busy { working("Working…") }
        }
        .neoBlock()
    }

    private var rawSensors: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SettingsWords(title: settingsText("Raw sensor data"),
                          note: settingsText("Dumps the last 24 hours of decoded per-sample sensor streams (heart rate, R-R, motion, steps, SpO₂, skin temperature, respiration, events) to a single CSV. All on \(Platform.deviceNounPhrase), nothing uploaded. Share it to help prototype and test sleep, activity and strength algorithms."))
            Button { data.exportRawSensorCSV(repo: model.repo) } label: {
                if data.rawCsvBusy { working("Exporting…") } else { Text("Export raw sensor data (CSV)") }
            }
            .buttonStyle(SettingsButtonStyle(tone: .grey))
            .disabled(data.rawCsvBusy)
            SettingsBody(settingsText("A read-only export of the decoded sensor streams MOVA already stores. Works on any strap. Nothing is written to your device, and nothing is uploaded."))
        }
        .neoBlock()
    }

    private func working(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: MovaMetrics.space2) {
            ProgressView().controlSize(.small)
            Text(text).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
        }
    }
}
