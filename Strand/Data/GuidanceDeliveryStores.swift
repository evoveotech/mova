import Foundation
import StrandAnalytics

// GuidanceDeliveryStores.swift — UserDefaults twins of the SharedPreferences stores
// behind Android's guidance delivery (spec 030). Kotlin oracles:
// `notif/GuidanceNotificationSettings.kt` ("mova_guidance_notifications"),
// `notif/DailyGuidanceAlerts.kt` `DailyGuidanceJournal` ("mova_daily_guidance_delivery"),
// and `notif/GuidanceWakeup.kt`'s store half ("mova_guidance_wakeups"). Same key names,
// same comparison semantics; delivery state is device-local by design (no schema, no
// backup whitelist — same as the Kotlin side).

/// Kotlin `dailyNightToken(source, start)` — "source|epochSecond".
func dailyNightToken(source: String, start: Int) -> String { "\(source)|\(start)" }

/// Kotlin `GuidanceNotificationSettings` — opt-in stamps, quiet-hours mode/fixed hours,
/// and the daily opt-in baseline.
final class GuidanceNotificationSettings {
    private let prefs: UserDefaults

    init(prefs: UserDefaults = UserDefaults(suiteName: "mova_guidance_notifications") ?? .standard) {
        self.prefs = prefs
    }

    private func optInKey(_ category: GuidanceCategory) -> String { "opted_in." + category.channelId }

    /// Kotlin `optedInAt` — epoch-MS stamp (Kotlin `Instant.ofEpochMilli`).
    func optedInAt(_ category: GuidanceCategory) -> Int64? {
        prefs.object(forKey: optInKey(category)) as? Int64
    }

    /// Kotlin `setOptedIn` — short-circuits on no-change; the DailyGuidance baseline is
    /// (re)written only when the opt-in state actually flips.
    func setOptedIn(_ category: GuidanceCategory, enabled: Bool, nowMs: Int64,
                    dailyBaseline: Set<String> = []) {
        let key = optInKey(category)
        if enabled == (prefs.object(forKey: key) != nil) { return }
        if enabled { prefs.set(nowMs, forKey: key) } else { prefs.removeObject(forKey: key) }
        if category == .dailyGuidance { prefs.set(Array(dailyBaseline), forKey: "daily_baseline") }
    }

    /// Kotlin `isDailyBaselineNight`.
    func isDailyBaselineNight(_ night: GuidanceEventKey) -> Bool {
        guard case .night(let sourceId, let start) = night else { return false }
        let baseline = prefs.stringArray(forKey: "daily_baseline") ?? []
        return baseline.contains(dailyNightToken(source: sourceId, start: start))
    }

    /// The current night's baseline tokens (for `setOptedIn` callers).
    static func baselineTokens(nights: [(sourceId: String, startedAt: Int)]) -> Set<String> {
        Set(nights.map { dailyNightToken(source: $0.sourceId, start: $0.startedAt) })
    }

    /// Kotlin `mode` ("quiet_mode", default `FollowSleepSchedule`).
    var mode: QuietHoursMode {
        get { prefs.string(forKey: "quiet_mode").flatMap(QuietHoursMode.init(rawValue:)) ?? .followSleepSchedule }
        set { prefs.set(newValue.rawValue, forKey: "quiet_mode") }
    }

    /// Kotlin `fixedHours` ("fixed_start"/"fixed_end" minute-of-day; absent, out-of-range,
    /// or equal → nil). Setting nil removes both.
    var fixedHours: FixedQuietHours? {
        get {
            guard let start = prefs.object(forKey: "fixed_start") as? Int,
                  let end = prefs.object(forKey: "fixed_end") as? Int,
                  (0..<1440).contains(start), (0..<1440).contains(end), start != end else { return nil }
            return FixedQuietHours(start: start, end: end)
        }
        set {
            guard let value = newValue else {
                prefs.removeObject(forKey: "fixed_start")
                prefs.removeObject(forKey: "fixed_end")
                return
            }
            precondition(value.start != value.end, "fixed quiet hours need distinct start/end")
            prefs.set(value.start, forKey: "fixed_start")
            prefs.set(value.end, forKey: "fixed_end")
        }
    }

    /// Kotlin `requestedPermission` — the prompt was already shown once.
    var requestedPermission: Bool {
        get { prefs.bool(forKey: "requested_permission") }
        set { prefs.set(newValue, forKey: "requested_permission") }
    }

    /// Kotlin `quietHours(sleep)` — mode + fixed + the live planned-sleep snapshot.
    func quietHours(sleep: PlannedSleepSchedule) -> QuietHoursPolicy {
        QuietHoursPolicy(mode: mode, fixed: fixedHours, sleep: sleep)
    }
}

/// Kotlin `DailyGuidanceJournal` — the durable per-night delivery claims ("date"
/// epoch-day + "night.<sourceId>" epoch-seconds; `Long.MIN_VALUE` → `Int64.min`).
final class DailyGuidanceJournal {
    private let prefs: UserDefaults
    private static let absent = Int64.min

    init(prefs: UserDefaults = UserDefaults(suiteName: "mova_daily_guidance_delivery") ?? .standard) {
        self.prefs = prefs
    }

    private func key(_ night: GuidanceEventKey) -> String {
        guard case .night(let sourceId, _) = night else { return "night." }
        return "night." + sourceId
    }

    private func long(_ key: String) -> Int64 {
        (prefs.object(forKey: key) as? Int64) ?? (prefs.object(forKey: key) as? Int).map(Int64.init) ?? Self.absent
    }

    /// Kotlin `consumed(day, night)`.
    func consumed(day: GuidanceEventKey, night: GuidanceEventKey) -> Bool {
        guard case .day(let date) = day, case .night(_, let start) = night else { return false }
        return Int64(date.toEpochDay) <= long("date") || Int64(start) <= long(key(night))
    }

    /// Kotlin `DailyGuidanceJournal.Claim`.
    struct Claim: Equatable {
        let day: Int64
        let night: Int64
    }

    /// Kotlin `previousClaim(night)`.
    func previousClaim(night: GuidanceEventKey) -> Claim {
        Claim(day: long("date"), night: long(key(night)))
    }

    /// Kotlin `restoreUnposted(night, previous)` — writes both stamps back.
    @discardableResult
    func restoreUnposted(night: GuidanceEventKey, previous: Claim) -> Bool {
        prefs.set(previous.day, forKey: "date")
        prefs.set(previous.night, forKey: key(night))
        return true
    }

    /// Kotlin `reserve(day, night)` — persist the claim before posting; ambiguous
    /// failures prefer a missed alert over a duplicate.
    @discardableResult
    func reserve(day: GuidanceEventKey, night: GuidanceEventKey) -> Bool {
        if consumed(day: day, night: night) { return false }
        guard case .day(let date) = day, case .night(_, let start) = night else { return false }
        prefs.set(Int64(date.toEpochDay), forKey: "date")
        prefs.set(Int64(start), forKey: key(night))
        return true
    }

    /// Kotlin `discardNight(night)` — mark the night handled without a post.
    func discardNight(_ night: GuidanceEventKey) {
        guard case .night(_, let start) = night, Int64(start) > long(key(night)) else { return }
        prefs.set(Int64(start), forKey: key(night))
    }
}

/// Kotlin `GuidanceWakeup`'s store half — a persisted defer survives relaunch;
/// the in-process/BGTask scheduling lives in `DailyGuidanceAlerts`.
final class GuidanceWakeupStore {
    private let prefs: UserDefaults
    private let suiteName: String?

    /// Test seam — inject an isolated `UserDefaults` (no suite name → `pending()`
    /// falls back to `dictionaryRepresentation`, which can see volatile keys).
    init(prefs: UserDefaults) {
        self.prefs = prefs
        self.suiteName = nil
    }

    /// Preferred init — keeps the suite name so `pending()` can read ONLY this suite's
    /// persistent domain (`dictionaryRepresentation` merges volatile/global domains,
    /// which Kotlin's per-file `SharedPreferences.getAll()` never sees).
    init(suiteName: String = "mova_guidance_wakeups") {
        self.suiteName = suiteName
        self.prefs = UserDefaults(suiteName: suiteName) ?? .standard
    }

    /// Kotlin `schedule` — stamp epoch-ms; the caller arms the platform wake.
    @discardableResult
    func schedule(key: String, atMs: Int64) -> Bool {
        prefs.set(atMs, forKey: key)
        return true
    }

    /// Kotlin `cancel`.
    func cancel(key: String) {
        prefs.removeObject(forKey: key)
    }

    /// Kotlin `takeDue` — consume the stamp iff its time has passed (epoch-ms vs now-ms).
    func takeDue(key: String, nowMs: Int64) -> Bool {
        guard let time = prefs.object(forKey: key) as? Int64, time <= nowMs else { return false }
        prefs.removeObject(forKey: key)
        return true
    }

    /// Kotlin `restore`'s read half — every armed key → epoch-ms, for re-arming at launch.
    /// Reads the suite's persistent domain so unrelated UserDefaults keys can't leak in
    /// (the Kotlin file holds nothing but wakeup stamps, so `getAll()` is safe there).
    func pending() -> [String: Int64] {
        let domain = suiteName.map { UserDefaults().persistentDomain(forName: $0) ?? [:] }
            ?? prefs.dictionaryRepresentation()
        var out: [String: Int64] = [:]
        for (key, value) in domain {
            if let time = value as? Int64 { out[key] = time }
            else if let time = value as? Int { out[key] = Int64(time) }
        }
        return out
    }
}
