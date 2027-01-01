import SwiftUI
import StrandDesign
import UserNotifications

@main
struct StrandApp: App {
    init() {
        // #1008: pin the pre-change Overnight-only default for existing installs before
        // anything reads it. Idempotent; a no-op on fresh installs and after the first launch.
        PuffinFlags.migrateContinuousHrvOvernightDefault()
        // noop→mova rebrand: carry stored state from the old `noop*` key names. Idempotent.
        AppModel.migrateNoopKeyNames()
        #if DEBUG
        // DEBUG-only promo-screenshot harness: when launched with `--demo-hour <Int>`, pin the Today
        // screen to that hour's day-cycle scene + a plausible per-hour stat frame. Runs synchronously
        // here, before the first Today render. No-op (active stays nil) when the arg is absent, so
        // Release is unaffected (whole harness is `#if DEBUG`). See DemoDayHarness.swift.
        DemoDayHarness.applyLaunchArgsIfNeeded()
        // DEBUG-only sync harness: `--demo-sync` drives the Today header's charge→sync control with a
        // synthetic battery + a looping sync signal, so the morph is watchable with no strap paired.
        // No-op (active stays false) when the arg is absent. See DemoSyncHarness.swift.
        DemoSyncHarness.applyLaunchArgsIfNeeded()
        #endif
        // Foreground presentation: without a delegate, macOS suppresses a notification's banner while the
        // app is frontmost, so a reminder tested with MOVA open would show nothing. Mirrors iOS.
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        // K5: tapping a scheduled morning-brief notification routes to Coach via the shared NavRouter.
        let router = NavRouter()
        _router = StateObject(wrappedValue: router)
        NotificationPresenter.shared.onCoachBriefTapped = { [weak router] in router?.openCoach() }
        NotificationPresenter.shared.onDailyGuidanceTapped = { [weak router] in router?.openToday() }
        // Spec 044: a tapped dose reminder opens the Medications page (the notification itself
        // deliberately names nothing, FR-03).
        NotificationPresenter.shared.onMedicationTapped = { [weak router] in router?.openMedications() }
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        // Spec 030: the daily-guidance delivery orchestrator (Kotlin `DailyGuidanceAlerts`).
        DailyGuidanceAlerts.configure(repo: model.repo, behavior: model.behavior,
                                      deviceRegistry: { [weak model] in model?.deviceRegistry })
        // Hosted account sync: silent ~30-minute cadence. The in-app timer covers the whole life
        // of this process — a macOS install is menu-bar resident, so the cadence is real whenever
        // the app is open. Dormant and cost-free while signed out (local-first).
        HostedSyncScheduler.shared.attach { await model.repo.syncLocalDataSource() }
        // Spec 044: re-arm dose reminders at launch — the bounded-horizon set lives in the
        // notification center, so a fresh launch rolls the horizon forward (Kotlin's
        // MedicationBootReceiver / launch reschedule twin).
        Task { await MedicationReminders.rebuild(repo: model.repo) }
    }

    @StateObject private var model: AppModel
    /// Shared cross-screen navigation hook (e.g. Live → Devices). The macOS shell (`RootView`)
    /// observes it and drives the sidebar selection.
    @StateObject private var router: NavRouter
    /// #267: drives a foreground sync kick when the window becomes active (no scenePhase hook
    /// existed on macOS before this).
    @Environment(\.scenePhase) private var scenePhase
    /// Appearance preference (System/Light/Dark). Default follows the OS; the Settings picker writes it.
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue
    /// Chart data-colour style (Titanium / Classic throwback). Re-colours gauges + charts.
    @AppStorage(ChartStyle.storageKey) private var chartStyleRaw = ChartStyle.titanium.rawValue
    /// Chrome accent colour (mint / WHOOP blue / custom). Chrome only — never the data colour worlds.
    @AppStorage(AccentColor.storageKey) private var accentRaw = AccentColor.mint.rawValue
    @AppStorage(AccentColor.customHexKey) private var accentCustomHex = AccentColor.defaultCustomHex

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.ble)   // #334: Today pull-to-sync reads BLEManager (no HR churn)
                .environmentObject(model.live)
                .environmentObject(model.repo)
                .environmentObject(model.profile)
                .environmentObject(model.behavior)
                .environmentObject(model.intelligence)
                .environmentObject(model.coach)
                .environmentObject(router)
                .environmentObject(UpdateStore.shared)
                // v5 L3: the shared stress check-in nudge surface, so the Breathe screen's passive
                // card observes the SAME instance the central detector (AppModel.evaluateStress) posts to.
                .environment(\.stressNudgeCenter, model.stressNudgeCenter)
                .frame(minWidth: 1000, minHeight: 700)
                .preferredColorScheme(AppearanceMode.resolve(appearanceRaw).colorScheme)
                // Keep date/number words on the same bundle language as every localized string. A pending
                // Settings change intentionally becomes active only after the documented reopen.
                .environment(\.locale, AppLanguage.activeLocale)
                .chartStyle(chartStyleRaw)
                .movaAccent(accentRaw, customHex: accentCustomHex)
                // Dynamic Type now scales the prose/label roles (StrandFont). Cap the upper end so the
                // fixed-geometry tiles/gauges stay legible at the largest accessibility sizes rather than
                // clipping; the common Larger-Text range still scales fully.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                // #267: pull a reasonably fresh sync when the window comes to the foreground rather than
                // waiting for the 900s periodic timer or an incidental reconnect. Floored at 90s and never
                // clock/empty-streak-suppressed (BackfillPolicy.shouldRun's .foreground case), so this is
                // a safe no-op on rapid re-focusing. Mirrors the iOS scenePhase == .active handler.
                // Single-param form (not the two-param `{ _, phase in }`) — that overload needs macOS 14,
                // this target is macOS 13.
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        model.ble.requestSync(.foreground)
                        HostedSyncScheduler.shared.appBecameActive()
                        // Spec 030: guidance-defer catch-up on foreground (Kotlin's
                        // receiver recheck; macOS has no BG task, the timer covers runtime).
                        DailyGuidanceAlerts.activateIfEnabled()
                        // Spec 044: foreground re-arm rolls the dose-reminder horizon
                        // (Kotlin's MedicationBootReceiver covers TIME_SET/TIMEZONE_CHANGED —
                        // a foreground rebuild is the macOS equivalent).
                        Task { await MedicationReminders.rebuild(repo: model.repo) }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 820)

        // Menu-bar extra: glanceable live HR + a compact popover.
        MenuBarExtra {
            MenuBarContent()
                .environmentObject(model)
                .environmentObject(model.repo)
                .environmentObject(model.live)
                .environment(\.locale, AppLanguage.activeLocale)
        } label: {
            MenuBarLabel()
                .environmentObject(model)
                .environmentObject(model.repo)
                .environmentObject(model.live)
                .environment(\.locale, AppLanguage.activeLocale)
        }
        .menuBarExtraStyle(.window)
    }
}
