import Foundation

/// Silent ~30-minute cadence for hosted account sync.
///
/// The Android twin is `SyncWorkerScheduler` (WorkManager, same period). There is no
/// user-visible surface: passes run through `HostedSyncStore.syncNow`, which is a no-op while
/// signed out (local-first) and whose work all suspends off the main actor inside URLSession
/// and GRDB, so a tick mid-typing or mid-scroll is unobservable.
///
/// How far the cadence actually reaches, by platform state:
/// - App in the foreground (either platform): the repeating Timer fires on the main run loop —
///   the full 30-minute cadence while the app is in use, with `tolerance` set so the wake can be
///   coalesced onto one the OS already scheduled (the standard power hint).
/// - iOS, backgrounded WITH a strap link: this app runs with `bluetooth-central`, so the process
///   is not suspended and the timer keeps firing — same cadence.
/// - iOS, backgrounded with no BLE link: the process is suspended and timers freeze;
///   `HostedSyncBackgroundScheduler`'s BGAppRefresh request is the best-effort wake (earliest =
///   `interval`; the actual time is the system's to choose — iOS offers no guaranteed 30-minute
///   background cadence).
/// - macOS: the app is generally running (menu-bar resident), so the timer covers it.
///
/// Every entry point funnels through `syncIfDue`: minimum spacing against the persisted
/// last-pass timestamp means a manual "Sync now" or a foreground catch-up resets the clock
/// rather than stacking a second pass, and `HostedSyncStore`'s process-wide in-flight gate
/// makes overlapping callers no-ops.
@MainActor
final class HostedSyncScheduler {
    static let shared = HostedSyncScheduler()

    /// Pass cadence: 30 minutes matches Android's `SyncWorkerScheduler` period and
    /// `StaleBatteryBackgroundScheduler`'s refresh ask. `nonisolated` so the pure due-check
    /// helper (and tests) can read it without an actor hop.
    nonisolated static let interval: TimeInterval = 30 * 60

    /// Timer coalescing hint so a tick can ride a wakeup the OS already scheduled.
    private static let timerTolerance: TimeInterval = 5 * 60

    private var store: HostedSyncStore?
    private var timer: Timer?

    private init() {}

    /// Wire once at launch with the repository's data-source provider. Idempotent — a later
    /// call re-reads the session and re-evaluates whether a pass is due without re-arming.
    func attach(localSourceProvider: @escaping () async -> SyncLocalDataSource?) {
        if store == nil {
            store = HostedSyncStore(localSourceProvider: localSourceProvider)
            let timer = Timer(timeInterval: Self.interval, repeats: true) { _ in
                Task { @MainActor in HostedSyncScheduler.shared.tick() }
            }
            timer.tolerance = Self.timerTolerance
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        // A sign-in may have run through another store instance (each surface owns one) —
        // refresh this one's view before the due check reads credentials.
        store?.reloadSession()
        tick()
    }

    /// scenePhase → .active entry point: the catch-up after a suspended stretch. The same
    /// due-check the timer runs, so rapid re-foregrounds stay cheap.
    func appBecameActive() { tick() }

    private func tick() {
        // Fresh manager each tick: credentials are read live from the keychain, so sign-in or
        // sign-out through any store instance is honoured without notification wiring.
        guard SyncAuthManager().isConfigured else { return }
        Task { await syncIfDue() }
    }

    /// The BGAppRefresh handler awaits this — the pass must finish (or be skipped) before the
    /// task reports back, or iOS kills the wake mid-write.
    func syncIfDue() async {
        guard SyncAuthManager().isConfigured, Self.isDue(lastSyncAt: lastSyncAt) else { return }
        #if os(iOS)
        // Low Power Mode defers scheduled passes — the user asked the OS to
        // stretch battery. Charging overrides: that IS the deep-drain window.
        // A manual "Sync now" bypasses this by calling `syncNow` directly.
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled || HostedSyncStore.hasExternalPower else { return }
        #endif
        _ = await store?.syncNow()
    }

    private var lastSyncAt: Date? {
        let t = UserDefaults.standard.double(forKey: HostedSyncStore.lastSyncDefaultsKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// True when the last completed pass is at least `interval` old — the single rule that keeps
    /// timer ticks, foreground catch-ups, background wakes and manual taps from stacking passes.
    /// Pure; pinned by `HostedSyncSchedulerTests`.
    nonisolated static func isDue(lastSyncAt: Date?, now: Date = Date(), interval: TimeInterval = HostedSyncScheduler.interval) -> Bool {
        guard let lastSyncAt else { return true }
        return now.timeIntervalSince(lastSyncAt) >= interval
    }
}
