import Foundation
import UserNotifications
import StrandAnalytics
import WhoopStore

/// Spec 044 — medication dose reminders (UNUserNotificationCenter).
///
/// ONE-SHOT calendar triggers over a bounded horizon ([horizonDays]), rebuilt wholesale on
/// plan change / app launch / foreground — the FR-04 pin, and the semantic twin of the Android
/// `AlarmManager` armed-set rebuild in `com.mova.notif.MedicationReminders`. Repeating calendar
/// triggers are deliberately NOT used: they cannot express `startDay`/`endDay` clipping, so a
/// bounded plan would keep firing past its end date. The dose materializer and this scheduler
/// read the SAME `MedicationSchedule.planOccurrences` output, so the alerts and the dose book
/// can never disagree about which instants exist.
///
/// Pending-request discipline: UNUserNotificationCenter drops pending requests past 64, so
/// instants clip soonest-first under [pendingCap] — a far-future plan can never crowd out
/// today's doses. `removePendingNotificationRequests` + re-add is a wholesale replace keyed
/// on the `med.rem.<id>.<ts>` prefix: delete and disable can never strand an orphaned request.
///
/// Privacy (FR-03): the notification title/body are two STATIC strings — no medicine name,
/// dose, or count can ever reach the lock screen. The plan id rides `userInfo` for the
/// deep-link (it never renders, and never leaves the device). AC-03 pins this in StrandTests.
@MainActor
enum MedicationReminders {

    /// The category the tap router (`NotificationPresenter`) keys on — the medication reminder
    /// is exempt from guidance quiet hours (NFR-03): a dose reminder is health-relevant, so it
    /// does NOT ride through `DailyGuidanceAlerts`' defer logic.
    /// Kotlin twin: `MedicationReminders.CHANNEL_ID`.
    static let notificationCategoryId = "mova_medication"

    private static let requestPrefix = "med.rem."

    /// The bounded scheduling horizon — the same 3 days Android arms alarms over (FR-04,
    /// NFR-01). Kotlin twin: `MedicationReminders.HORIZON_DAYS`.
    private static let horizonDays = 3

    /// Headroom under the 64-pending cap — the app's other schedulers (wind-down, coach brief,
    /// smart-alarm backup) hold requests of their own.
    private static let pendingCap = 48

    /// The generic, privacy-safe payload (FR-03). Kept as a function so StrandTests can pin
    /// that the rendered text is STATIC — whatever the plan says, nothing of it leaks.
    static func makeContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Medication reminder")
        content.body = String(localized: "Time for your dose.")
        content.sound = .default
        content.categoryIdentifier = notificationCategoryId
        return content
    }

    /// The (medicationId, instant) pairs the rebuild would arm: every ENABLED plan's
    /// `planOccurrences` over the horizon, sorted soonest-first and clipped under
    /// [pendingCap]. Pure + nonisolated — StrandTests pins the ordering/cap/enable rules
    /// without standing up a notification center. Kotlin twin: the same pipeline inlined in
    /// `MedicationReminders.reschedule`.
    nonisolated static func plannedInstants(medications: [MedicationRow], now: Int)
        -> [(medicationId: String, ts: Int)] {
        var instants: [(medicationId: String, ts: Int)] = []
        for med in medications where med.enabled {
            for ts in MedicationSchedule.planOccurrences(
                timesJson: med.timesJson,
                weekdaysJson: med.weekdaysJson,
                startDay: med.startDay,
                endDay: med.endDay,
                from: now,
                horizonDays: horizonDays
            ) {
                instants.append((med.id, ts))
            }
        }
        instants.sort { $0.ts < $1.ts }
        return Array(instants.prefix(pendingCap))
    }

    /// Rebuild the pending request set: drop every `med.rem.*` request, then add one request
    /// per scheduled instant of every ENABLED plan inside the horizon (soonest-first under
    /// the pending cap). O(#medications × horizon), one-shot per change (NFR-01).
    static func rebuild(medications: [MedicationRow]) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(requestPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        let now = Int(Date().timeIntervalSince1970)
        let instants = plannedInstants(medications: medications, now: now)
        guard !instants.isEmpty else { return }

        // First plan with a live instant asks for authorization once — a predictable moment,
        // mirroring `WindDownNudge.setEnabled`. Denial is not re-asked; requests still get
        // added so a later Settings grant needs no app-side bookkeeping.
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }

        for (medId, ts) in instants {
            let content = makeContent()
            // The plan id rides the silent payload for the tap-through deep-link — it never
            // renders, and the payload never leaves the device (FR-03).
            content.userInfo = ["medicationId": medId]
            let comps = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: Date(timeIntervalSince1970: TimeInterval(ts))
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(
                identifier: "\(requestPrefix)\(medId).\(ts)",
                content: content,
                trigger: trigger
            ))
        }
    }

    /// Launch / foreground re-arm: pull the plans and rebuild. Cheap no-op shape — the work
    /// is two reads + a bounded schedule pass (NFR-01).
    static func rebuild(repo: Repository) async {
        await rebuild(medications: await repo.enabledMedications())
    }
}
