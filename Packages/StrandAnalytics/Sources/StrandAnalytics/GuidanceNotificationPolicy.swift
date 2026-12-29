import Foundation

// GuidanceNotificationPolicy.swift — Kotlin twin of
// `android/app/src/main/java/com/mova/notif/GuidanceNotificationPolicy.kt` (spec 030).
// Keep the two byte-identical in behaviour: this pure policy decides Post/Skip/Recheck
// for a guidance event, and both platforms must agree at every boundary.
//
// `Instant` is Int64 epoch MILLISECONDS — Kotlin's opt-in/acceptance/save stamps are
// `Instant`s built from `System.currentTimeMillis()`, and `occurredAt > optedInSince`
// flips when both land in the same second, so the delivery path keeps ms precision.
// `LocalDate` is `CivilDate`; times are minute-of-day Ints. The quiet-hours layer
// (`GuidanceQuietHours.swift`) works in epoch SECONDS internally — its bounds are all
// whole-second instants, so floor(ms/1000) is provably equivalent at every comparison;
// this file converts at that boundary.

/// Kotlin twin: `GuidanceCategory` — the daily delivery window as minute-of-day opens/closes.
public enum GuidanceCategory: String, Equatable, Hashable, Sendable {
    case goalProgress = "GoalProgress"
    case dailyGuidance = "DailyGuidance"

    /// `LocalTime.of(8,0)` / `LocalTime.of(7,0)` as minutes since midnight.
    public var opens: Int {
        switch self {
        case .goalProgress: return 8 * 60
        case .dailyGuidance: return 7 * 60
        }
    }

    /// `LocalTime.of(21,0)` / `LocalTime.of(13,0)`.
    public var closes: Int {
        switch self {
        case .goalProgress: return 21 * 60
        case .dailyGuidance: return 13 * 60
        }
    }

    /// The Kotlin `GuidanceCategory.channelId` extension (it lives in
    /// `GuidanceNotificationSettings.kt` — same channel table).
    public var channelId: String {
        switch self {
        case .goalProgress: return "mova_goal_progress"
        case .dailyGuidance: return "mova_daily_guidance"
        }
    }
}

/// Kotlin twin: `GuidanceEventKey` — the durable dedup tokens a delivery claims.
public enum GuidanceEventKey: Equatable, Hashable, Sendable {
    /// `GoalWeekKey(goalId, createdAt epoch-ms, weekStart epoch-ms)`.
    case goalWeek(goalId: Int64, createdAt: Int64, weekStart: Int64)
    /// `Day(date)`.
    case day(CivilDate)
    /// `Night(sourceId, start epoch-SECONDS — `dailyNightToken` uses `epochSecond`).
    case night(sourceId: String, start: Int)
}

/// Kotlin twin: `GuidanceEvent`.
public struct GuidanceEvent: Equatable, Sendable {
    public let category: GuidanceCategory
    public let keys: Set<GuidanceEventKey>
    public let occurredAt: Int64    // epoch ms
    public let expiresAt: Int64     // epoch ms

    public init(category: GuidanceCategory, keys: Set<GuidanceEventKey>, occurredAt: Int64, expiresAt: Int64) {
        self.category = category
        self.keys = keys
        self.occurredAt = occurredAt
        self.expiresAt = expiresAt
    }
}

/// Namespace for the Kotlin `GuidanceNotificationPolicy.kt` top-level functions —
/// Swift spells them as statics on a caseless enum (same shape `DailyRecommendations`
/// and `Goals` use). Kotlin twin: `GuidanceNotificationPolicy.kt`.
public enum GuidanceNotificationPolicy {

    /// Kotlin twin: `dailyGuidanceEvent` — the DailyGuidance event for a current-day actionable
    /// result accepted before now.
    public static func dailyGuidanceEvent(
        result: DailyRecommendations.Result,
        acceptedAt: Int64,
        now: Int64,
        in zoneId: String
    ) -> GuidanceEvent? {
        let night: DailyRecommendations.Night
        switch result {
        case .sleepOpportunity(let n): night = n
        case .activityCheckIn(let n, _, _, _, _): night = n
        case .insufficient, .noMatch: return nil
        }
        let zone = LocalCivil.zone(zoneId)
        let date = LocalCivil.localDate(at: Int(now / 1000), in: zone)
        // `night.endedAt > acceptedAt`: Kotlin compares Instant(end epoch-s) to the ms stamp —
        // `Int64(end) * 1000 > acceptedAtMs` is exact, including the sub-second floor case.
        if night.wakeDay != date.dayKey ||
            LocalCivil.localDate(at: night.endedAt, in: zone).dayKey != date.dayKey ||
            Int64(night.endedAt) * 1000 > acceptedAt || acceptedAt > now || night.startedAt >= night.endedAt {
            return nil
        }
        return GuidanceEvent(
            category: .dailyGuidance,
            keys: [.day(date), .night(sourceId: night.sourceId, start: night.startedAt)],
            occurredAt: acceptedAt,
            expiresAt: Int64(LocalCivil.zoned(date.plusDays(1).atStartOfDay, in: zoneId, overlap: .earlier)) * 1000)
    }

    /// Kotlin twin: `guidanceDelivery` — pass a currently valid candidate, the category's
    /// delivery gate and the durable consumed keys; the guard ORDER is parity-relevant.
    public static func guidanceDelivery(
        event: GuidanceEvent?,
        enabledAndAllowed: Bool,
        optedInSince: Int64?,
        consumed: Set<GuidanceEventKey>,
        quietHours: QuietHoursPolicy,
        now: Int64,
        in zoneId: String
    ) -> GuidanceDelivery {
        guard let event, enabledAndAllowed, let optedInSince,
              event.occurredAt > optedInSince, event.occurredAt <= now, event.expiresAt > now,
              !event.keys.contains(where: { consumed.contains($0) }) else {
            return .skip
        }

        let zone = LocalCivil.zone(zoneId)
        let today = LocalCivil.localDate(at: Int(now / 1000), in: zone)
        let end = Int64(LocalCivil.zoned(today.atTime(minuteOfDay: event.category.closes), in: zoneId, overlap: .earlier)) * 1000
        let deliveryDay = now >= end ? today.plusDays(1) : today
        if event.category == .dailyGuidance && !event.keys.contains(.day(today)) {
            return .skip
        }

        let opening = Int64(LocalCivil.zoned(deliveryDay.atTime(minuteOfDay: event.category.opens), in: zoneId, overlap: .earlier)) * 1000
        var candidate = max(now, opening)
        while candidate < event.expiresAt {
            let date = LocalCivil.localDate(at: Int(candidate / 1000), in: zone)
            let close = Int64(LocalCivil.zoned(date.atTime(minuteOfDay: event.category.closes), in: zoneId, overlap: .earlier)) * 1000
            if candidate >= close {
                candidate = Int64(LocalCivil.zoned(date.plusDays(1).atTime(minuteOfDay: event.category.opens), in: zoneId, overlap: .earlier)) * 1000
                continue
            }
            // The seconds-domain resolve is exact: interval bounds are whole seconds, so
            // floor(candidate/1000) gives identical `contains`/`recheckAt` answers.
            let effective = quietHours.resolve(now: Int(candidate / 1000), in: zoneId)
            guard let interval = effective.interval, interval.contains(Int(candidate / 1000)) else {
                return candidate == now ? .post : .recheck(at: candidate)
            }
            guard let boundarySec = effective.recheckAt else { return .skip }
            let boundary = Int64(boundarySec) * 1000
            if boundary <= candidate { return .skip }
            let boundaryDate = LocalCivil.localDate(at: Int(boundary / 1000), in: zone)
            candidate = max(boundary,
                            Int64(LocalCivil.zoned(boundaryDate.atTime(minuteOfDay: event.category.opens), in: zoneId, overlap: .earlier)) * 1000)
        }
        return .skip
    }

}

/// Kotlin twin: `GuidanceDelivery` (`recheck.at` is epoch ms).
public enum GuidanceDelivery: Equatable, Sendable {
    case skip
    case post
    case recheck(at: Int64)
}
