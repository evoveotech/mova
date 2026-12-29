import Foundation
import UserNotifications
import StrandAnalytics
#if os(iOS)
import BackgroundTasks
#endif

// DailyGuidanceAlerts.swift — Kotlin twin of `notif/DailyGuidanceAlerts.kt` (+ the
// scheduling half of `GuidanceWakeup.kt`), spec 030 / roadmap M3.
//
// Android defers delivery with WorkManager + AlarmManager; Apple's equivalents:
//   - an in-process DispatchSourceTimer while running (like CoachBriefScheduler),
//   - a BGAppRefreshTaskRequest(earliestBeginDate:) on iOS (`<bundle>.dailyguidance`),
//   - the persisted wakeup store (`mova_guidance_wakeups`) so a defer survives relaunch —
//     `activateIfEnabled()` on foreground/launch drains `takeDue` and re-arms the rest.
// Same contract on both platforms: best-effort wake, re-evaluate from current state.
//
// Authorization note: Android's `channels.status` is synchronous; UNUserNotificationCenter
// is async-only. `refreshAuthorization()` keeps a cached "deliverable" flag — refreshed
// at every evaluate/foreground/permission answer — and `allowedAtAcceptance()` reads that
// cache so `RecommendationSnapshot.replace` can stamp synchronously like Kotlin.

enum DailyGuidanceAlerts {
    static let category = GuidanceCategory.dailyGuidance
    /// The notification's `categoryIdentifier` — Kotlin `category.channelId`, also the
    /// key under which the opt-in stamp is stored.
    static let notificationCategoryId = GuidanceCategory.dailyGuidance.channelId   // "mova_daily_guidance"
    private static let wakeupKey = "daily"                  // GuidanceWakeup.DAILY
    private static let requestIdentifier = "mova.daily-guidance" // Kotlin WORK
    private static let whoopSource = "my-whoop"             // WhoopRepository.WHOOP_SOURCE

    // Stores (UserDefaults twins of the SharedPreferences files).
    static var settings = GuidanceNotificationSettings()
    static var journal = DailyGuidanceJournal()
    static var wakeups = GuidanceWakeupStore()

    // App dependencies, injected once from each app root (the Kotlin `app`/`context`).
    private static var readEvidence: (() async -> GuidanceEvidence)?
    private static var activeSourceId: (() async -> String?)?
    private static var readBehavior: (() -> BehaviorStore?)?

    /// Wire the orchestrator to the app's repository, behavior store and active-device
    /// source. `deviceRegistry` is a live reader because `AppModel.deviceRegistry` is
    /// nil until the store opens (Kotlin reads `deviceRegistry.activeDeviceId()` at
    /// evaluation time the same way). Called from `StrandApp.init` / `StrandiOSApp.init`.
    static func configure(repo: Repository, behavior: BehaviorStore,
                          deviceRegistry: @escaping () -> DeviceRegistry?) {
        readEvidence = { await repo.guidanceEvidence() }
        readBehavior = { behavior }
        activeSourceId = { await MainActor.run { deviceRegistry()?.activeDeviceId } }
    }

    // MARK: - Authorization cache (the `GuidanceNotificationChannels.status` twin)

    /// Whether MOVA may deliver a notification RIGHT NOW, as last resolved.
    /// `nil` until the first `refreshAuthorization()` completes.
    private static var cachedDeliverable: Bool?

    /// Kotlin `channels.status(category) == Available` — on Apple the single app-level
    /// authorization is the gate (no channel importance analog; OOS-03).
    static func authorizationDeliverable(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    /// Refresh the cached authorization answer; returns the fresh value.
    @discardableResult
    static func refreshAuthorization() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let ok = authorizationDeliverable(settings.authorizationStatus)
        cachedDeliverable = ok
        return ok
    }

    /// Kotlin `allowedAtAcceptance(context)` — opt-in present AND notifications
    /// deliverable, read synchronously from the cache for the snapshot stamp.
    static func allowedAtAcceptance() -> Bool {
        settings.optedInAt(category) != nil && (cachedDeliverable ?? false)
    }

    // MARK: - Entry points (Kotlin `recheck` / `cancel`)

    /// Kotlin `recheck` — no-op unless opted in; the evaluation itself is serialized
    /// through `RecommendationSnapshot.withMutation` so it never runs mid-import.
    static func recheck() {
        guard settings.optedInAt(category) != nil else { return }
        Task { await run() }
    }

    /// Kotlin `cancel` — drop the persisted defer, the platform wake, and any
    /// delivered notification.
    static func cancel() {
        wakeups.cancel(key: wakeupKey)
        cancelPlatformWake()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
    }

    /// Kotlin `run(app)` — the mutation gate gives the Kotlin `Mutex` + snapshot
    /// `withMutation` semantics in one.
    static func run() async {
        await RecommendationSnapshot.withMutation { await evaluate() }
    }

    /// Foreground/launch catch-up — Kotlin's BOOT/TIMEZONE receivers + `restore` +
    /// `recheck`. Drain any due defer, re-arm a still-future one.
    static func activateIfEnabled() {
        Task { _ = await refreshAuthorization() }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if wakeups.takeDue(key: wakeupKey, nowMs: nowMs) {
            recheck()
        } else if let atMs = wakeups.pending()[wakeupKey] {
            armPlatformWake(atMs: atMs)
        }
    }

    // MARK: - Evaluate (Kotlin `DailyGuidanceAlerts.evaluate` — same gate order)

    private static func evaluate() async {
        guard let optIn = settings.optedInAt(category) else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let zoneId = TimeZone.current.identifier
        let zone = TimeZone.current
        let local = LocalCivil.localDateTime(at: Int(nowMs / 1000), in: zone)
        // `local.toLocalTime() >= category.closes` — minute-of-day compare is exact here.
        if local.secondOfDay / 60 >= category.closes { return }

        let source = await activeSourceId?() ?? whoopSource
        guard let evidence = await readEvidence?() else { return }
        guard let acceptedAt = evidence.eligibleAcceptance(optedIn: optIn, nowMs: nowMs) else { return }

        // Kotlin `logicalDay(local)` = (now − 4h).toLocalDate, resolved in-zone.
        let localDate = local.date
        let day = LocalCivil.localDate(at: Int(nowMs / 1000) - Repository.logicalDayRolloverHour * 3600,
                                       in: zone)
        if day != localDate {
            if evidence.nights.contains(where: { $0.wakeDay == localDate.dayKey }) {
                deferRun(atMs: Int64(LocalCivil.zoned(
                    localDate.atTime(minuteOfDay: category.opens), in: zoneId, overlap: .earlier)) * 1000)
            }
            return
        }

        let result = evidence.evaluate(now: Int(nowMs / 1000), zone: zone, day: day.dayKey)
        guard let event = GuidanceNotificationPolicy.dailyGuidanceEvent(result: result, acceptedAt: acceptedAt,
                                             now: nowMs, in: zoneId),
              let night = event.keys.first(where: { if case .night = $0 { return true }; return false })
        else { return }
        let dayKey = GuidanceEventKey.day(day)
        if settings.isDailyBaselineNight(night) { return }
        if journal.consumed(day: dayKey, night: night) { return }

        guard await refreshAuthorization() else {
            journal.discardNight(night)
            return
        }

        switch await currentDecision(event: event) {
        case .recheck(let at): deferRun(atMs: at)
        case .skip: break
        case .post:
            // Identity re-verify — same source, same zone, same event (Kotlin's post-block).
            guard (await activeSourceId?() ?? whoopSource) == source,
                  TimeZone.current.identifier == zoneId,
                  let latest = await readEvidence?() else { return }
            let checkedAt = Int64(Date().timeIntervalSince1970 * 1000)
            let latestEvent = GuidanceNotificationPolicy.dailyGuidanceEvent(
                result: latest.evaluate(now: Int(checkedAt / 1000), zone: zone, day: day.dayKey),
                acceptedAt: acceptedAt, now: checkedAt, in: zoneId)
            guard latestEvent == event else { return }

            wakeups.cancel(key: wakeupKey)
            cancelPlatformWake()
            let previous = journal.previousClaim(night: night)
            guard journal.reserve(day: dayKey, night: night) else { return }

            let pending: GuidanceDelivery? = await MainActor.run { () -> GuidanceDelivery? in
                if cachedDeliverable != true || settings.optedInAt(category) != optIn { return nil }
                if TimeZone.current.identifier != zoneId {
                    return .recheck(at: Int64(Date().timeIntervalSince1970 * 1000))
                }
                switch currentDecision(event: event) {
                case .post:
                    postNotification()
                    return nil
                case let other: return other
                }
            }
            if let pending, journal.restoreUnposted(night: night, previous: previous),
               case .recheck(let at) = pending {
                deferRun(atMs: at)
            }
        }
    }

    /// Kotlin `decision(...)` — a fresh `guidanceDelivery` call against the live stores.
    /// `@MainActor` because the plan reads the MainActor-isolated stores (Kotlin reads
    /// SharedPreferences synchronously — the same one-shot snapshot each decision).
    @MainActor
    private static func currentDecision(event: GuidanceEvent) -> GuidanceDelivery {
        GuidanceNotificationPolicy.guidanceDelivery(
            event: event, enabledAndAllowed: true, optedInSince: settings.optedInAt(category),
            consumed: [], quietHours: settings.quietHours(sleep: plannedSleepSchedule()),
            now: Int64(Date().timeIntervalSince1970 * 1000), in: TimeZone.current.identifier)
    }

    /// Kotlin `plannedSleepSchedule(SmartAlarmStore, WindDownStore)` — Apple reads
    /// `BehaviorStore`'s smart-alarm fields + `WindDownNudge`'s wind-down plan. The
    /// per-weekday wake map (`perDayWakeOverrides`, #554/#1864) is the shared wake
    /// override both features read, so it plays Kotlin's `alarm.targetOverrides`;
    /// `smartAlarmMinutes` is `alarm.targetMinutes`. Apple retired the alarm window
    /// (`behavior.smartAlarmWindow` was never read) → `phoneWindowMinutes` 0.
    @MainActor
    static func plannedSleepSchedule() -> PlannedSleepSchedule {
        let b = readBehavior?()
        let overrides = WindDownNudge.perDayWakeOverrides
        let target = b?.smartAlarmMinutes ?? 7 * 60
        return PlannedSleepSchedule(
            sleepNeedMinutes: WindDownNudge.sleepNeedMinutes,
            windDownEnabled: WindDownNudge.isEnabled,
            phoneAlarmEnabled: b?.smartAlarmEnabled ?? false,
            phoneWakeDays: b?.smartAlarmWeekdays ?? [],
            phoneWindowMinutes: 0,
            wakeMinuteFor: { overrides[$0] ?? target })
    }

    // MARK: - Defer (Kotlin `defer` = GuidanceWakeup.schedule + delayed work)

    private static func deferRun(atMs: Int64) {
        wakeups.schedule(key: wakeupKey, atMs: atMs)
        armPlatformWake(atMs: atMs)
    }

    private static var macTimer: DispatchSourceTimer?

    private static func armPlatformWake(atMs: Int64) {
        let at = Date(timeIntervalSince1970: TimeInterval(atMs) / 1000)
        #if os(iOS)
        submitBackgroundRequest(at: at)
        #endif
        // The in-process wake covers a running app on both platforms (Kotlin's exact
        // AlarmManager is inexact-but-real too); the BG task / launch catch-up covers
        // suspension. Timers are cheap — re-arm on every defer.
        macTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0.05, at.timeIntervalSinceNow))
        timer.setEventHandler {
            Task {
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                if wakeups.takeDue(key: wakeupKey, nowMs: nowMs) { await run() }
            }
        }
        timer.resume()
        macTimer = timer
    }

    private static func cancelPlatformWake() {
        macTimer?.cancel()
        macTimer = nil
        #if os(iOS)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: bgTaskIdentifier)
        #endif
    }

    // MARK: - Post (Kotlin `postGuidanceNotification`)

    private static func postNotification() {
        let content = UNMutableNotificationContent()
        // `category.titleRes` + `R.string.guidance_notifications_open_today`.
        content.title = String(localized: "Daily guidance")
        content.body = String(localized: "Open Today to see your recommendation.")
        content.categoryIdentifier = notificationCategoryId
        // No sound: Kotlin posts at IMPORTANCE_LOW. No `setTimeoutAfter` analog (OOS-02).
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: requestIdentifier, content: content, trigger: nil))
    }

    // MARK: - iOS background task (the WorkManager half)

    #if os(iOS)
    /// `BGTaskSchedulerPermittedIdentifiers` entry — matches Info.plist / project.yml
    /// (same `$(PRODUCT_BUNDLE_IDENTIFIER).*` pattern as `.coachbrief`).
    static let bgTaskIdentifier = (Bundle.main.bundleIdentifier ?? "com.evoveo.mova") + ".dailyguidance"

    /// Register the BG task handler. MUST run before launch finishes — `StrandiOSApp.init`.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: bgTaskIdentifier, using: nil) { task in
            let refresh = task as? BGAppRefreshTask ?? task
            let worker = Task {
                await run()
                if let pending = wakeups.pending()[wakeupKey] {
                    submitBackgroundRequest(at: Date(timeIntervalSince1970: TimeInterval(pending) / 1000))
                }
                refresh.setTaskCompleted(success: true)
            }
            task.expirationHandler = {
                worker.cancel()
                task.setTaskCompleted(success: false)
            }
        }
    }

    private static func submitBackgroundRequest(at: Date) {
        let request = BGAppRefreshTaskRequest(identifier: bgTaskIdentifier)
        request.earliestBeginDate = at
        try? BGTaskScheduler.shared.submit(request)
    }
    #endif
}
