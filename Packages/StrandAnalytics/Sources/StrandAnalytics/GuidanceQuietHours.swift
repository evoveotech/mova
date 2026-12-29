import Foundation

// GuidanceQuietHours.swift — Kotlin twin of
// `android/app/src/main/java/com/mova/notif/GuidanceQuietHours.kt` (spec 030).
// Keep the two byte-identical in behaviour: the quiet-hours policy gates when a guidance
// notification may post, and both platforms must agree on every boundary.
//
// Type mapping from java.time: `Instant` is Int epoch seconds, `LocalTime` is an Int
// minute-of-day, `LocalDate` is `CivilDate`, `LocalDateTime` is `CivilDateTime`
// (date + second-of-day). `ZoneId` is a `TimeZone`; the `atZone` /
// `withEarlierOffsetAtOverlap` / `withLaterOffsetAtOverlap` resolution rules are
// reimplemented in `LocalCivil` (a zone's offsets only change at DST transitions, so
// enumerating them around the wall time recovers every candidate instant).
//
// The `SmartAlarmStore`/`WindDownStore` reads stay in the app layer — see
// `Strand/Data/GuidanceDeliveryStores.swift`'s `plannedSleepSchedule` adapter, which
// maps them onto `WindDownNudge` + `BehaviorStore`.

// MARK: - Civil time (java.time equivalents)

/// The overlap rule `ZonedDateTime.with*OffsetAtOverlap` applies to an ambiguous
/// wall time; gaps resolve the same way either path (shift forward to the gap's end).
public enum CivilOverlap {
    case earlier
    case later
}

/// java `LocalDate`: a calendar day, no zone. Arithmetic is epoch-day based.
public struct CivilDate: Equatable, Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// `LocalDate.toEpochDay`. Resolved in UTC so no device zone can skew it.
    public var toEpochDay: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(
            calendar: calendar, year: year, month: month, day: day))!
        return Int(date.timeIntervalSince1970) / 86_400
    }

    public static func fromEpochDay(_ epochDay: Int) -> CivilDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: TimeInterval(epochDay) * 86_400)
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return CivilDate(year: comps.year!, month: comps.month!, day: comps.day!)
    }

    /// `LocalDate.plusDays`.
    public func plusDays(_ days: Int) -> CivilDate {
        CivilDate.fromEpochDay(toEpochDay + days)
    }

    /// `LocalDate.minusDays`.
    public func minusDays(_ days: Int) -> CivilDate { plusDays(-days) }

    /// `Calendar.DAY_OF_WEEK`: 1=Sun…7=Sat, matching the Kotlin call sites'
    /// `date.dayOfWeek.value % 7 + Calendar.SUNDAY`.
    public var dayOfWeek: Int { ((toEpochDay + 4) % 7 + 7) % 7 + 1 }

    /// `LocalDate.atTime(LocalTime minuteOfDay)`.
    public func atTime(minuteOfDay: Int) -> CivilDateTime {
        CivilDateTime(date: self, secondOfDay: minuteOfDay * 60)
    }

    /// `LocalDate.atStartOfDay()` — the wall time, not an instant.
    public var atStartOfDay: CivilDateTime { CivilDateTime(date: self, secondOfDay: 0) }

    /// `yyyy-MM-dd`, matching `LocalDate.toString`.
    public var dayKey: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (lhs: CivilDate, rhs: CivilDate) -> Bool {
        lhs.toEpochDay < rhs.toEpochDay
    }
}

/// java `LocalDateTime`: a wall time — date + seconds-of-day, zone-free. Internally
/// kept as (epochDay, secondOfDay) so `plusMinutes`/`minusMinutes` normalize across
/// day edges exactly like java's field arithmetic.
public struct CivilDateTime: Equatable, Hashable, Sendable {
    public private(set) var epochDay: Int
    public private(set) var secondOfDay: Int

    public init(date: CivilDate, secondOfDay: Int) {
        let days = secondOfDay >= 0 ? secondOfDay / 86_400 : -((-secondOfDay - 1) / 86_400) - 1
        self.epochDay = date.toEpochDay + days
        self.secondOfDay = secondOfDay - days * 86_400
    }

    private init(epochDay: Int, secondOfDay: Int) {
        self.epochDay = epochDay
        self.secondOfDay = secondOfDay
    }

    public var date: CivilDate { CivilDate.fromEpochDay(epochDay) }

    /// `LocalDateTime.minusMinutes` — wall-time arithmetic, zone-free.
    public func minusMinutes(_ minutes: Int) -> CivilDateTime {
        CivilDateTime(epochDay: epochDay, secondOfDay: secondOfDay - minutes * 60)
    }

    /// `LocalDateTime.plusMinutes`.
    public func plusMinutes(_ minutes: Int) -> CivilDateTime {
        CivilDateTime(epochDay: epochDay, secondOfDay: secondOfDay + minutes * 60)
    }
}

/// `LocalDateTime.atZone(zone)` with the overlap rules java applies: enumerate every
/// instant whose zoned wall time equals `local`, pick by `overlap` (java's plain
/// `atZone` resolves ambiguity to the earlier offset — pass `.earlier`); when the wall
/// time falls in a DST gap, shift forward to the gap's end exactly like
/// `ZonedDateTime.ofLocal`.
public enum LocalCivil {
    private static let day = 86_400

    static func zone(_ id: String) -> TimeZone {
        TimeZone(identifier: id) ?? TimeZone(secondsFromGMT: 0)!
    }

    static func calendar(for zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// The wall time (`epochDay`, `secondOfDay`) `instant` shows in `zone`.
    static func wallSeconds(at instant: Int, in zone: TimeZone) -> (epochDay: Int, secondOfDay: Int) {
        let comps = calendar(for: zone).dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: Date(timeIntervalSince1970: TimeInterval(instant)))
        let date = CivilDate(year: comps.year!, month: comps.month!, day: comps.day!)
        return (date.toEpochDay, (comps.hour! * 60 + comps.minute!) * 60 + comps.second!)
    }

    /// The date `instant` shows in `zone` — `Instant.atZone(zone).toLocalDate()`.
    public static func localDate(at instant: Int, in zone: TimeZone) -> CivilDate {
        CivilDate.fromEpochDay(wallSeconds(at: instant, in: zone).epochDay)
    }

    /// `Instant.atZone(zone).toLocalDateTime()`.
    public static func localDateTime(at instant: Int, in zone: TimeZone) -> CivilDateTime {
        let wall = wallSeconds(at: instant, in: zone)
        return CivilDateTime(date: CivilDate.fromEpochDay(wall.epochDay), secondOfDay: wall.secondOfDay)
    }

    /// `Instant.now` in epoch seconds (the package's `Instant`).
    public static func now() -> Int { Int(Date().timeIntervalSince1970) }

    /// `LocalDateTime.atZone(zone)` + `with<Overlap>OffsetAtOverlap()`.
    public static func zoned(_ local: CivilDateTime, in zoneId: String, overlap: CivilOverlap) -> Int {
        let zone = zone(zoneId)
        // The wall time expressed as if it were UTC — every real candidate instant is
        // `u - offset` for some offset the zone takes near it.
        let u = local.epochDay * day + local.secondOfDay
        var offsets: Set<Int> = [
            zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(u - day))),
            zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(u))),
            zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(u + day))),
        ]
        // Collect the offsets on both sides of every transition within a day of the
        // wall time — any ambiguous or gapped wall is inside that span.
        var scan = Date(timeIntervalSince1970: TimeInterval(u - day))
        let limit = Date(timeIntervalSince1970: TimeInterval(u + day))
        while let transition = zone.nextDaylightSavingTimeTransition(after: scan), transition < limit {
            offsets.insert(zone.secondsFromGMT(for: transition - 1))
            offsets.insert(zone.secondsFromGMT(for: transition))
            scan = transition
        }
        let candidates = offsets
            .map { u - $0 }
            .filter { wallSeconds(at: $0, in: zone) == (local.epochDay, local.secondOfDay) }
            .sorted()
        if let first = candidates.first, let last = candidates.last {
            return overlap == .earlier ? first : last
        }
        // Gap: find the spring-forward transition whose skipped wall interval contains
        // `u` and shift forward by the gap length (java's `ofLocal` uses offsetAfter,
        // so the wall `u` resolves to `u - before` — e.g. 02:15 in a 02:00→03:00 gap
        // lands on the instant whose wall is 03:15, not the transition itself).
        scan = Date(timeIntervalSince1970: TimeInterval(u - day))
        while let transition = zone.nextDaylightSavingTimeTransition(after: scan), transition < limit {
            let t = Int(transition.timeIntervalSince1970)
            let before = zone.secondsFromGMT(for: transition - 1)
            let after = zone.secondsFromGMT(for: transition)
            if after > before, u >= t + before, u < t + after { return u - before }
            scan = transition
        }
        return u - zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(u)))
    }
}

// MARK: - Quiet hours (Kotlin twin)

/// Kotlin twin: `QuietHoursMode`.
public enum QuietHoursMode: String, Equatable, Sendable {
    case fixed = "Fixed"
    case followSleepSchedule = "FollowSleepSchedule"
}

/// Kotlin twin: `FixedQuietHours(start: LocalTime, end: LocalTime)` — times are
/// minute-of-day (`LocalTime.ofSecondOfDay(start * 60)` on the Kotlin side).
public struct FixedQuietHours: Equatable, Sendable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }

    /// Kotlin twin: `FixedQuietHours.onWakeDate`.
    public func onWakeDate(_ date: CivilDate, in zoneId: String) -> QuietInterval? {
        if start == end { return nil }
        let startDate = start > end ? date.minusDays(1) : date
        return GuidanceQuietHours.quietInterval(startDate.atTime(minuteOfDay: start), date.atTime(minuteOfDay: end), in: zoneId)
    }
}

/// Kotlin twin: `PlannedSleepSchedule` — `wakeMinuteFor` is the per-weekday target reader
/// (`alarm::targetFor`; the Apple adapter feeds `WindDownNudge.wakeMinutes(forWeekday:)`).
public struct PlannedSleepSchedule: Sendable {
    public let sleepNeedMinutes: Int
    public let windDownEnabled: Bool
    public let phoneAlarmEnabled: Bool
    public let phoneWakeDays: Set<Int>
    public let phoneWindowMinutes: Int
    public let wakeMinuteFor: @Sendable (Int) -> Int

    public init(sleepNeedMinutes: Int, windDownEnabled: Bool, phoneAlarmEnabled: Bool,
                phoneWakeDays: Set<Int>, phoneWindowMinutes: Int = 0,
                wakeMinuteFor: @escaping @Sendable (Int) -> Int) {
        self.sleepNeedMinutes = sleepNeedMinutes
        self.windDownEnabled = windDownEnabled
        self.phoneAlarmEnabled = phoneAlarmEnabled
        self.phoneWakeDays = phoneWakeDays
        self.phoneWindowMinutes = phoneWindowMinutes
        self.wakeMinuteFor = wakeMinuteFor
    }

    /// Kotlin twin: `PlannedSleepSchedule.wakeOn` — the wall time, not an instant.
    public func wakeOn(_ date: CivilDate) -> CivilDateTime {
        date.atStartOfDay.plusMinutes(wakeMinuteFor(date.dayOfWeek))
    }

    /// Kotlin twin: `PlannedSleepSchedule.intervalOn`. The `!windDownEnabled` arm is
    /// the phone-alarm path: deadline wall = `(target + window) % 1440` on the wake
    /// date, `end` is the deadline INSTANT minus the window (Kotlin's
    /// `Instant.minusSeconds`, not a wall shift).
    public func intervalOn(_ date: CivilDate, in zoneId: String) -> QuietInterval? {
        let weekday = date.dayOfWeek
        let hasPlan = windDownEnabled ||
            (phoneAlarmEnabled && (phoneWakeDays.isEmpty || phoneWakeDays.contains(weekday)))
        if !hasPlan { return nil }
        if !windDownEnabled {
            let deadlineMin = (wakeMinuteFor(weekday) + phoneWindowMinutes) % (24 * 60)
            let deadline = LocalCivil.zoned(date.atTime(minuteOfDay: deadlineMin), in: zoneId, overlap: .earlier)
            let end = deadline - phoneWindowMinutes * 60
            let bedtime = LocalCivil.zoned(
                LocalCivil.localDateTime(at: end, in: LocalCivil.zone(zoneId))
                    .minusMinutes(sleepNeedMinutes),
                in: zoneId, overlap: .earlier)
            return bedtime < end ? QuietInterval(start: bedtime, end: end) : nil
        }
        let wake = wakeOn(date)
        return GuidanceQuietHours.quietInterval(wake.minusMinutes(sleepNeedMinutes), wake, in: zoneId)
    }
}

/// Kotlin twin: `QuietInterval` — half-open `[start, end)`.
public struct QuietInterval: Equatable, Sendable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }

    /// Kotlin twin: `QuietInterval.contains`.
    public func contains(_ now: Int) -> Bool { now >= start && now < end }
}

/// Namespace for the Kotlin `GuidanceQuietHours.kt` top-level functions —
/// Swift spells them as statics on a caseless enum (same shape `DailyRecommendations`
/// and `Goals` use). Kotlin twin: `GuidanceQuietHours.kt`.
public enum GuidanceQuietHours {

    /// Kotlin twin: `quietInterval` — earlier offset
    /// for the start, later for the end; nil when the resolved pair doesn't open.
    public static func quietInterval(_ start: CivilDateTime, _ end: CivilDateTime, in zoneId: String) -> QuietInterval? {
        let startInstant = LocalCivil.zoned(start, in: zoneId, overlap: .earlier)
        let endInstant = LocalCivil.zoned(end, in: zoneId, overlap: .later)
        return startInstant < endInstant ? QuietInterval(start: startInstant, end: endInstant) : nil
    }
}

/// Kotlin twin: `QuietHoursSource`.
public enum QuietHoursSource: String, Equatable, Sendable {
    case fixed = "Fixed"
    case planned = "Planned"
    case fixedFallback = "FixedFallback"
    case plannedWithFixedFallback = "PlannedWithFixedFallback"
    case paused = "Paused"
}

/// The Kotlin `EffectiveQuietHours` result record.
public struct EffectiveQuietHours: Equatable, Sendable {
    public let source: QuietHoursSource
    public let interval: QuietInterval?
    public let recheckAt: Int?

    public init(source: QuietHoursSource, interval: QuietInterval?, recheckAt: Int? = nil) {
        self.source = source
        self.interval = interval
        self.recheckAt = recheckAt
    }
}

/// Kotlin twin: `QuietHoursPolicy`. `resolve` supplies the dated preview, the delivery gate
/// and its next boundary from one result.
public struct QuietHoursPolicy: Sendable {
    public let mode: QuietHoursMode
    public let fixed: FixedQuietHours?
    public let sleep: PlannedSleepSchedule

    public init(mode: QuietHoursMode, fixed: FixedQuietHours?, sleep: PlannedSleepSchedule) {
        self.mode = mode
        self.fixed = fixed
        self.sleep = sleep
    }

    /// Kotlin twin: `QuietHoursPolicy.resolve`.
    public func resolve(now: Int, in zoneId: String) -> EffectiveQuietHours {
        let zone = LocalCivil.zone(zoneId)
        let today = LocalCivil.localDate(at: now, in: zone)
        let windows = (-1...2).map { onWakeDate(today.plusDays($0), in: zoneId) }
        let merged = mergeIntervals(windows)
        if let active = merged.first(where: { $0.interval?.contains(now) == true }) {
            return EffectiveQuietHours(source: active.source, interval: active.interval,
                                       recheckAt: active.interval?.end)
        }
        // A missing plan still owns the time before its nominal wake — same rule as Kotlin.
        let next = windows.first { entry in
            guard let end = entry.interval?.end ?? entry.recheckAt else { return false }
            return now < end
        }
        if let nextInterval = next?.interval {
            return merged.first { $0.interval?.contains(nextInterval.start) == true }!
        }
        return next ?? EffectiveQuietHours(source: .paused, interval: nil)
    }

    /// Kotlin twin: `QuietHoursPolicy.mergeIntervals`.
    private func mergeIntervals(_ windows: [EffectiveQuietHours]) -> [EffectiveQuietHours] {
        var merged: [EffectiveQuietHours] = []
        for window in windows.filter({ $0.interval != nil }).sorted(by: { $0.interval!.start < $1.interval!.start }) {
            let interval = window.interval!
            guard let previous = merged.last, let previousInterval = previous.interval,
                  interval.start <= previousInterval.end else {
                merged.append(window)
                continue
            }
            let source = previous.source == window.source ? window.source : .plannedWithFixedFallback
            let combined = QuietInterval(start: previousInterval.start, end: max(previousInterval.end, interval.end))
            merged[merged.count - 1] = EffectiveQuietHours(source: source, interval: combined, recheckAt: combined.start)
        }
        return merged
    }

    /// Kotlin twin: `QuietHoursPolicy.onWakeDate`.
    private func onWakeDate(_ date: CivilDate, in zoneId: String) -> EffectiveQuietHours {
        let fixedInterval = fixed?.onWakeDate(date, in: zoneId)
        if mode == .fixed {
            guard let fixedInterval else { return EffectiveQuietHours(source: .paused, interval: nil) }
            return EffectiveQuietHours(source: .fixed, interval: fixedInterval, recheckAt: fixedInterval.start)
        }
        if let planned = sleep.intervalOn(date, in: zoneId) {
            return EffectiveQuietHours(source: .planned, interval: planned, recheckAt: planned.start)
        }
        if let fixedInterval {
            return EffectiveQuietHours(source: .fixedFallback, interval: fixedInterval, recheckAt: fixedInterval.start)
        }
        let wake = LocalCivil.zoned(sleep.wakeOn(date), in: zoneId, overlap: .later)
        return EffectiveQuietHours(source: .paused, interval: nil, recheckAt: wake)
    }
}
