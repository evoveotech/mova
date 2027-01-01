import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA settings: the top page

/// Settings from the top, or straight on one group. Both can reach every other settings page.
struct SettingsRoot: View {
    let model: AppModel
    let section: SettingsGroup?
    @State private var showAppleWatchSetup = false

    var body: some View {
        Group {
            if let section { page(section) } else { SettingsHomePage(model: model) }
        }
        // Values, not views, so tapping the tab again can take them off its path (#198).
        .navigationDestination(for: SettingsGroup.self) { group in
            page(group)
                .background(StrandPalette.surfaceBase.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $showAppleWatchSetup) {
            AppleWatchSetupView(onClose: { showAppleWatchSetup = false })
        }
    }

    @ViewBuilder private func page(_ group: SettingsGroup) -> some View {
        switch group {
        case .you:        SettingsYouPage(model: model)
        case .strap:      SettingsStrapPage(model: model)
        case .look:       SettingsLookPage()
        case .units:      SettingsUnitsPage()
        case .lockScreen: SettingsLockScreenPage()
        case .extras:     SettingsExtrasPage()
        case .scores:     SettingsScoresPage(model: model)
        case .backup:     SettingsBackupPage(model: model)
        case .storage:    StorageView()
        case .backupSync: BackupSyncView()
        case .appleWatch: AppleWatchAboutView(onStartSetup: { showAppleWatchSetup = true })
        }
    }
}

struct SettingsHomePage: View {
    let model: AppModel
    @State private var showScoringGuide = false
    @State private var showHowItWorks = false

    var body: some View {
        SettingsPage(settingsText("Settings")) {
            SettingsYouBlock()
            SettingsAccountBlock(model: model)
            SettingsStrapBlock(model: model)
            SettingsTiles()
            SettingsStreak(repo: model.repo)
            help
            tagline
        }
        .sheet(isPresented: $showScoringGuide) {
            ScoringGuideView(onClose: { showScoringGuide = false })
        }
        .sheet(isPresented: $showHowItWorks) {
            HowMovaWorksView(onClose: { showHowItWorks = false })
        }
    }

    @ViewBuilder private var help: some View {
        NeoSectionTitle("Help")
        SettingsRows {
            Button { showHowItWorks = true } label: {
                SettingsGoRow(title: settingsText("How MOVA works"),
                              note: settingsText("Sleep sorting, scores, recording, and where your numbers come from."),
                              symbol: "lightbulb")
            }
            Button { showScoringGuide = true } label: {
                SettingsGoRow(title: settingsText("How your scores work"),
                              note: settingsText("Charge, Effort and Rest (and how they differ from WHOOP)."),
                              symbol: "star")
            }
            NavigationLink(value: SettingsGroup.appleWatch) {
                SettingsGoRow(title: settingsText("About Apple Watch data"),
                              note: settingsText("Use MOVA with just an Apple Watch. What it's great at, and where it's lighter than a strap."),
                              symbol: "applewatch")
            }
        }
        .buttonStyle(SettingsPressStyle())
    }

    /// The product-direction footer — the classic settings tail ("Built by · Evoveo
    /// Tech") carried into Neo: what MOVA is, that an account is optional, and
    /// who makes it.
    private var tagline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("MOVA — local-first fitness companion built for any band, on an open device-driver architecture.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Sign in for cloud sync across all your devices, or run fully offline without an account.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("By Evoveo Tech.").font(NeoStyle.label).foregroundStyle(StrandPalette.textTertiary)
        }
        .neoBlock()
    }
}

// MARK: You

private struct SettingsYouBlock: View {
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    var body: some View {
        NavigationLink(value: SettingsGroup.you) {
            VStack(spacing: 14) {
                HStack(spacing: MovaMetrics.space3) {
                    SettingsAvatar(size: 64)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("You").font(NeoStyle.tileNumber).foregroundStyle(StrandPalette.textPrimary)
                        Text(summary).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(NeoStyle.cardTitle)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                HStack(spacing: MovaMetrics.space2) {
                    NeoFact("Max heart rate", value: "\(profile.hrMax)", unit: settingsText("bpm"))
                    NeoFact("Heart zones", value: profile.hasCustomHRZones
                              ? settingsText("Custom") : settingsText("Default"))
                }
            }
            .neoBlock(.heart, radius: NeoStyle.heroRadius)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        let imperial = unitSystemRaw == UnitSystem.imperial.rawValue
        return [String(localized: "\(profile.age) years"),
                SettingsMeasure.height(profile.heightCm, imperial: imperial),
                SettingsMeasure.weight(profile.weightKg, imperial: imperial)].joined(separator: ", ")
    }
}

// MARK: Account

/// The hosted-sync entry point — a state-aware row opening the shared
/// `HostedSyncView` sheet. Same contract as the classic More-index
/// `AccountEntryCard`: the account is optional, the app works fully without it,
/// and the row reflects sign-in state (name/email + provider) once configured.
/// Re-reads the persisted session on appear and on sheet-dismiss — a read taken
/// during the protected-data window would otherwise latch signed-out.
struct SettingsAccountBlock: View {
    let model: AppModel
    @StateObject private var store: HostedSyncStore
    @State private var showAccount = false

    init(model: AppModel) {
        self.model = model
        _store = StateObject(wrappedValue: HostedSyncStore { await model.repo.syncLocalDataSource() })
    }

    private var title: String {
        if !store.isSignedIn { return String(localized: "MOVA account") }
        if let name = store.displayName, !name.isEmpty { return name }
        return store.email ?? String(localized: "MOVA account")
    }

    var body: some View {
        Button { showAccount = true } label: {
            SettingsRows {
                SettingsGoRow(title: title,
                              note: store.isSignedIn
                                  ? settingsText("Signed in — syncing across your devices")
                                  : settingsText("Optional: sign in to sync your data across devices"),
                              symbol: store.isSignedIn
                                  ? "person.crop.circle.badge.checkmark"
                                  : "person.crop.circle.badge.plus",
                              hue: .charge)
            }
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityHint("Double tap to open account and sync")
        .onAppear { store.reloadSession() }
        .sheet(isPresented: $showAccount, onDismiss: { store.reloadSession() }) {
            HostedSyncView(repo: model.repo, onClose: { showAccount = false })
        }
    }
}

/// The wearer's photo, or a person on the heart colour until there is one.
struct SettingsAvatar: View {
    let size: CGFloat
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        Group {
            if profile.hasAvatar { ProfileAvatarView(imageData: profile.avatarImageData, size: size) }
            else { NeoSpot("person", hue: .heart, size: size) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(profile.hasAvatar ? settingsText("Your profile photo") : settingsText("No profile photo set"))
    }
}

enum SettingsMeasure {
    static func height(_ cm: Double, imperial: Bool) -> String {
        guard imperial else { return "\(String(format: "%.0f", cm)) cm" }
        let parts = UnitFormatter.cmToFeetInches(cm)
        return "\(parts.feet)′ \(parts.inches)″"
    }

    static func weight(_ kg: Double, imperial: Bool) -> String {
        imperial ? "\(String(format: "%.0f", UnitFormatter.kgToPounds(kg))) lb" : "\(String(format: "%.1f", kg)) kg"
    }
}

// MARK: Strap

/// Reads the live connection, which can change every second, so it stays apart from the rest of the page.
private struct SettingsStrapBlock: View {
    let model: AppModel
    @EnvironmentObject private var live: LiveState
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title).font(NeoStyle.name)
                    Spacer(minLength: MovaMetrics.space2)
                    if live.charging == true, live.batteryPct != nil { Text("Charging").font(NeoStyle.label) }
                }
                .foregroundStyle(StrandPalette.textPrimary)
                HStack(alignment: .center) {
                    NeoNumber(live.batteryPct.map { "\(Int($0.rounded()))" }, unit: "%", font: NeoStyle.heroNumber)
                    Spacer()
                    Image(systemName: batterySymbol).font(.system(.largeTitle, weight: .semibold))
                        .foregroundStyle(batteryHue.strong)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(spokenBattery)

            NeoCompareBar((live.batteryPct ?? 0) / 100, color: batteryHue.strong, track: NeoStyle.trackOnHue)
            Text(live.strapStatusDetail.neoNamed).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingsButtons {
                Button("Re-scan") { model.scan() }.buttonStyle(SettingsButtonStyle())
                Button("Disconnect") { model.disconnect() }.buttonStyle(SettingsButtonStyle(tone: .white))
                    .disabled(!live.connected && !live.bonded)
            }
            NavigationLink(value: SettingsGroup.strap) {
                HStack {
                    Text(canRename ? "Strap name, log and syncing" : "Strap log and syncing").font(NeoStyle.name)
                    Spacer()
                    Image(systemName: "chevron.right").font(NeoStyle.name).accessibilityHidden(true)
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(minHeight: NeoStyle.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsPressStyle())
        }
        .neoBlock(live.connectionStatusIsActive ? .charge : .warm, radius: NeoStyle.heroRadius)
    }

    private var canRename: Bool { selectedWhoopModelRaw == WhoopModel.whoop4.rawValue }

    /// The same four states as `connectionStatusLabel`, in plainer words.
    private var title: String {
        if live.connectionStatusIsActive { return settingsText("Strap connected") }
        if live.connected && live.bonded { return settingsText("Live heart rate only, not fully paired") }
        if live.connected { return settingsText("Connected, still pairing") }
        return settingsText("Strap not connected")
    }

    private var spokenBattery: String {
        guard let pct = live.batteryPct else { return settingsText("Battery not known yet") }
        let whole = Int(pct.rounded())
        return live.charging == true ? settingsText("Battery \(whole)% · Charging") : settingsText("Battery \(whole)%")
    }

    private var batteryHue: NeoHue {
        guard let pct = live.batteryPct else { return .charge }
        return pct <= 15 ? .heart : pct <= 30 ? .effort : .charge
    }

    private var batterySymbol: String {
        guard let pct = live.batteryPct else { return "battery.0percent" }
        if live.charging == true { return "battery.100percent.bolt" }
        return pct > 87 ? "battery.100percent" : pct > 62 ? "battery.75percent"
            : pct > 37 ? "battery.50percent" : pct > 12 ? "battery.25percent" : "battery.0percent"
    }
}

// MARK: Group tiles

private struct SettingsTiles: View {
    @AppStorage(AccentColor.storageKey) private var accentRaw = AccentColor.mint.rawValue
    @AppStorage(ChartStyle.storageKey) private var chartStyleRaw = ChartStyle.titanium.rawValue
    @AppStorage(SceneBackgroundPrefs.enabledKey) private var showDayCycleBackground = true
    @AppStorage(CardAppearancePrefs.opacityKey) private var cardOpacityPercent = CardAppearancePrefs.defaultPercent
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(ClockFormatPreference.defaultsKey) private var clockFormatRaw = ClockFormatPreference.system.rawValue

    @AppStorage(UnitPrefs.liveActivityKey) private var liveActivityEnabled = true
    @AppStorage(UnitPrefs.liftLiveActivityKey) private var liftLiveActivityEnabled = true
    @AppStorage(UnitPrefs.syncLiveActivityKey) private var syncLiveActivityEnabled = true
    @AppStorage(PuffinFlags.journalReminderKey) private var journalReminderEnabled = true

    @AppStorage(HydrationStore.enabledKey) private var hydrationEnabled = false
    @AppStorage(PuffinFlags.autoDetectWorkoutsKey) private var autoDetectWorkoutsEnabled = false
    @AppStorage("workoutKeepScreenOn") private var workoutKeepScreenOn = false
    @AppStorage("mova.coachEnabled") private var coachEnabled = true
    @AppStorage(LiveSessionPrefs.enabledKey) private var liveSessionsEnabled = true
    @AppStorage("mova.liquidTodayEnabled") private var liquidTodayEnabled = true

    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.hrvWindowKey) private var hrvWindowRaw = HrvWindow.whole.rawValue

    var body: some View {
        pair {
            SettingsTile(.look, "Look", look, symbol: "paintpalette", hue: .rest)
            SettingsTile(.units, "Units and language", units, symbol: "ruler", hue: .oxygen)
        }
        pair {
            SettingsTile(.lockScreen, "Lock Screen and reminders",
                         count([liveActivityEnabled, liftLiveActivityEnabled, syncLiveActivityEnabled, journalReminderEnabled]),
                         symbol: "lock.iphone", hue: .warm)
            SettingsTile(.extras, "Extras",
                         count([hydrationEnabled, autoDetectWorkoutsEnabled, workoutKeepScreenOn, coachEnabled,
                                liveSessionsEnabled, liquidTodayEnabled]),
                         symbol: "sparkle", hue: .effort)
        }
        pair {
            SettingsTile(.scores, "Scores and HRV", scores, symbol: "waveform.path.ecg", hue: .breath)
            SettingsTile(.backup, "Backup and data", settingsText("Export, import, storage"),
                         symbol: "externaldrive", hue: .plain)
        }
    }

    private func pair<Tiles: View>(@ViewBuilder _ tiles: () -> Tiles) -> some View {
        HStack(spacing: 10) { tiles() }.fixedSize(horizontal: false, vertical: true)
    }

    private func count(_ switches: [Bool]) -> String {
        String(localized: "\(switches.filter { $0 }.count) of \(switches.count) on")
    }

    private var look: String {
        let preset = ThemePreset.matching(accent: .resolve(accentRaw), chart: .resolve(chartStyleRaw),
                                          backdrop: showDayCycleBackground, cardOpacity: cardOpacityPercent)
        switch AppearanceMode.resolve(appearanceRaw) {
        case .system: return String(localized: "\(preset.label) preset, theme follows your iPhone")
        case .light:  return String(localized: "\(preset.label) preset, light theme")
        case .dark:   return String(localized: "\(preset.label) preset, dark theme")
        }
    }

    private var units: String {
        let body = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        let temperature = TemperatureUnit(rawValue: temperatureRaw) ?? body.temperatureMatching
        let twentyFour = ClockFormat.uses24Hour(preference: .from(stored: clockFormatRaw),
                                                systemUses24Hour: AppClock.systemUses24Hour)
        return [body == .imperial ? settingsText("Imperial") : settingsText("Metric"),
                temperature == .fahrenheit ? "°F" : "°C",
                twentyFour ? settingsText("24-hour clock") : settingsText("12-hour clock")].joined(separator: ", ")
    }

    private var scores: String {
        [effortScaleRaw == EffortScale.whoop.rawValue ? settingsText("Effort 0 to 21") : settingsText("Effort 0 to 100"),
         hrvWindowRaw == HrvWindow.deep.rawValue ? settingsText("HRV in deep sleep") : settingsText("HRV all night")]
            .joined(separator: ", ")
    }
}

private struct SettingsTile: View {
    let group: SettingsGroup
    let title: LocalizedStringKey
    let note: String
    let symbol: String
    let hue: NeoHue

    init(_ group: SettingsGroup, _ title: LocalizedStringKey, _ note: String, symbol: String, hue: NeoHue) {
        self.group = group; self.title = title; self.note = note; self.symbol = symbol; self.hue = hue
    }

    var body: some View {
        NavigationLink(value: group) {
            VStack(alignment: .leading, spacing: 3) {
                if hue == .plain {
                    // The grey tile is the same grey as `.plain`'s solid spot in dark mode.
                    Image(systemName: symbol).font(.system(.title3, weight: .semibold))
                        .foregroundStyle(StrandPalette.surfaceRaised)
                        .frame(width: 44, height: 44)
                        .background(StrandPalette.textPrimary, in: Circle())
                } else {
                    NeoSpot(symbol, hue: hue, size: 44)
                }
                Spacer(minLength: MovaMetrics.space3)
                Text(title).font(.system(.headline, weight: .bold)).foregroundStyle(StrandPalette.textPrimary)
                Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .padding(MovaMetrics.space4)
            .frame(maxWidth: .infinity, minHeight: 166, maxHeight: .infinity, alignment: .topLeading)
            .background(hue == .plain ? NeoStyle.track : hue.pale,
                        in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: Streak

/// Days in a row with a Charge score (#569).
private struct SettingsStreak: View {
    @ObservedObject var repo: Repository

    var body: some View {
        let today = AnalyticsEngine.dayString(Int(Date().timeIntervalSince1970),
                                              offsetSec: TimeZone.current.secondsFromGMT())
        let streak = StreakCalculator.streaks(dayKeys: repo.days.map(\.day),
                                              qualified: repo.days.map { $0.recovery != nil }, today: today)
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Streak").font(NeoStyle.name)
                number(streak.current, streak.current == 1 ? settingsText("day in a row") : settingsText("days in a row"),
                       font: NeoStyle.blockNumber, unit: NeoStyle.cardTitle)
            }
            Spacer(minLength: MovaMetrics.space3)
            VStack(alignment: .trailing, spacing: 0) {
                Text("Longest").font(NeoStyle.body).foregroundStyle(NeoStyle.onSceneSoft)
                number(streak.longest, streak.longest == 1 ? settingsText("day") : settingsText("days"),
                       font: NeoStyle.tileNumber, unit: NeoStyle.unit)
            }
        }
        .foregroundStyle(NeoStyle.onScene)
        .padding(.horizontal, NeoStyle.blockPadding)
        .padding(.vertical, MovaMetrics.space4)
        .background(NeoStyle.scene(.steady).sky,
                    in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func number(_ value: Int, _ word: String, font: Font, unit: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "\(value)").font(font).monospacedDigit()
            Text(word).font(unit)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }
}