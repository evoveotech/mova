import Foundation

// MARK: - Spec 044 FR-04: the medication reminder planner
//
// MedicationSchedule — the pure day/time math behind medication reminders, shared verbatim
// with Kotlin (`com.mova.analytics.MedicationSchedule`). It answers ONE question: "which
// unix-second instants does this plan fire at?", so the iOS `UNCalendarNotificationTrigger`
// set and the Android `AlarmManager` set land on the same wall-clock instants.
//
// All math is LOCAL wall-clock: times like "08:00" mean 08:00 in the device's timezone
// whatever the offset — across a DST boundary the same "08:00" produces a different unix
// second, which is exactly what the oracle's DST-adjacent fixture pins. Weekday numbers are
// ISO 8601 (1=Monday…7=Sunday) — the `weekdaysJson` encoding — NOT Foundation's
// `Calendar.weekday` (1=Sunday); `isoWeekday` is the single conversion point on both sides.
//
// Parity contract: byte-identical output with the Kotlin twin for every input; pinned by
// `Tools/MedScheduleOracle` (Swift generates, `MedicationScheduleTest.kt` asserts verbatim,
// `MedicationScheduleTests.swift` mirrors the literals back so Swift cannot drift either).

public enum MedicationSchedule {

    /// One validated "HH:MM" plan time, kept as (hour, minute) so ordering is numeric.
    public struct PlanTime: Equatable, Comparable, Sendable {
        public let hour: Int
        public let minute: Int
        /// Kotlin twin: `MedicationSchedule.PlanTime.compareTo`.
        public static func < (a: PlanTime, b: PlanTime) -> Bool {
            a.hour != b.hour ? a.hour < b.hour : a.minute < b.minute
        }
    }

    /// A strictly-typed JSON array element. JSONDecoder keeps Bool/Int/Double/String distinct
    /// — which `JSONSerialization`'s NSNumber CANNOT do (`NSNumber(1) is Bool` is true, so
    /// `item is Bool` would silently eat the integer 1 — the very bug the oracle's
    /// `weekday-garbage` fixture exists to pin). Kotlin `JSONArray.opt(i)` is already
    /// strictly typed, so this is the only place the strictness can live.
    private enum JSONScalar {
        case bool(Bool), int(Int), double(Double), string(String), other
    }

    private struct JSONValue: Decodable {
        let scalar: JSONScalar
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { scalar = .bool(b) }
            else if let n = try? c.decode(Int.self) { scalar = .int(n) }
            else if let d = try? c.decode(Double.self) { scalar = .double(d) }
            else if let s = try? c.decode(String.self) { scalar = .string(s) }
            else { scalar = .other }
        }
    }

    /// Strict top-level JSON array decode; any non-array/malformed payload → [].
    private static func jsonArray(_ json: String) -> [JSONScalar] {
        guard let data = json.data(using: .utf8),
              let arr = try? JSONDecoder().decode([JSONValue].self, from: data) else { return [] }
        return arr.map(\.scalar)
    }

    /// Parse a stored `timesJson` payload into validated, sorted, de-duplicated times.
    /// Malformed JSON or non-"HH:MM" entries drop out individually; a payload that yields no
    /// valid time returns [] (the caller treats it as "nothing to schedule"). Mirrors the
    /// Kotlin `parseTimes` byte-for-byte.
    /// Kotlin twin: `MedicationSchedule.parseTimes`.
    public static func parseTimes(_ timesJson: String) -> [PlanTime] {
        var out: [PlanTime] = []
        var seen = Set<PlanTime>()
        for scalar in jsonArray(timesJson) {
            guard case .string(let s) = scalar,
                  let t = parseHHMM(s), !seen.contains(t) else { continue }
            seen.insert(t)
            out.append(t)
        }
        return out.sorted()
    }

    /// Parse a stored `weekdaysJson` payload into the ISO weekday set. [] (or a malformed
    /// payload) means EVERY day — the Kotlin twin treats both identically. Booleans are
    /// never weekdays; doubles truncate like Kotlin's `Number.toInt()` (an out-of-Int-range
    /// double clamps to MIN/MAX there, which fails the 1..7 range test the same way skipping
    /// does here — NaN→0 rejects identically too).
    /// Kotlin twin: `MedicationSchedule.parseWeekdays`.
    public static func parseWeekdays(_ weekdaysJson: String) -> Set<Int> {
        var out = Set<Int>()
        for scalar in jsonArray(weekdaysJson) {
            let n: Int?
            switch scalar {
            case .int(let v): n = v
            case .double(let d):
                n = (d.isFinite && d >= -2_147_483_648 && d <= 2_147_483_647) ? Int(d) : nil
            case .bool, .string, .other: n = nil
            }
            if let n, (1...7).contains(n) { out.insert(n) }
        }
        return out
    }

    /// Strict "HH:MM" — exactly two digits, colon, two digits, hour 0-23, minute 0-59.
    /// Anything else (spaces, single-digit hour, "8:00am") is not a plan time. Pure ASCII so
    /// the Kotlin `Char` checks agree byte-for-byte.
    /// Kotlin twin: `MedicationSchedule.parseHHMM`.
    public static func parseHHMM(_ s: String) -> PlanTime? {
        let chars = Array(s)
        guard chars.count == 5, chars[2] == ":" else { return nil }
        /// Kotlin twin: `MedicationSchedule.digit`.
        func digit(_ c: Character) -> Int? {
            guard let v = c.wholeNumberValue, c.isASCII else { return nil }
            return v
        }
        guard let h1 = digit(chars[0]), let h2 = digit(chars[1]),
              let m1 = digit(chars[3]), let m2 = digit(chars[4]) else { return nil }
        let hour = h1 * 10 + h2, minute = m1 * 10 + m2
        guard hour <= 23, minute <= 59 else { return nil }
        return PlanTime(hour: hour, minute: minute)
    }

    /// ISO 8601 weekday (1=Mon…7=Sun) of a local day, from a Gregorian-calendar `weekday`
    /// component (1=Sun…7=Sat). Sun(1)→7, Mon(2)→1, … Sat(7)→6. This side only — Kotlin's
    /// `java.time.DayOfWeek.value` is already ISO, so the twin needs no conversion.
    public static func isoWeekday(fromCalendarWeekday weekday: Int) -> Int {
        (weekday + 5) % 7 + 1
    }

    /// The yyyy-MM-dd day key of an instant in `zone` — the unit `startDay`/`endDay` clip by.
    /// Lexicographic compare IS chronological compare for this format.
    /// Kotlin twin: `MedicationSchedule.dayKey`.
    public static func dayKey(of instant: Int, zone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(instant)))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Spec FR-04 core: the unix-second instants this (times × weekdays) grid fires at,
    /// strictly after `from`, scanning `horizonDays` local days starting at `from`'s own day
    /// (day 0 included — its earlier times just fall before `from` and filter out).
    ///
    /// - `times`: validated "HH:MM" strings (already parsed or raw — raw strings re-validate;
    ///   invalid entries are ignored).
    /// - `weekdays`: ISO weekday numbers; EMPTY = every day.
    /// - Days are walked by local-midnight +1-day calendar math, so a 23- or 25-hour DST day
    ///   still lands each "HH:MM" on the right wall-clock reading.
    /// Kotlin twin: `MedicationSchedule.nextOccurrences`.
    public static func nextOccurrences(
        times rawTimes: [String],
        weekdays: Set<Int>,
        from: Int,
        horizonDays: Int,
        zone: TimeZone = .current
    ) -> [Int] {
        let times = rawTimes.compactMap(parseHHMM).sorted()
        guard !times.isEmpty, horizonDays > 0 else { return [] }
        let validWeekdays = weekdays.filter { (1...7).contains($0) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        var dayStart = cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(from)))
        var out: [Int] = []
        for _ in 0..<horizonDays {
            let weekday = cal.component(.weekday, from: dayStart)
            let iso = isoWeekday(fromCalendarWeekday: weekday)
            if validWeekdays.isEmpty || validWeekdays.contains(iso) {
                let ymd = cal.dateComponents([.year, .month, .day], from: dayStart)
                for t in times {
                    var c = ymd
                    c.hour = t.hour
                    c.minute = t.minute
                    c.second = 0
                    guard let instant = cal.date(from: c) else { continue }
                    let ts = Int(instant.timeIntervalSince1970)
                    if ts > from { out.append(ts) }
                }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: dayStart) else { break }
            dayStart = cal.startOfDay(for: next)
        }
        return out
    }

    /// The plan-level wrapper the schedulers call: decode the stored JSON encodings, run the
    /// grid, then clip each instant to the plan's `[startDay, endDay]` day-key window (endDay
    /// nil = unbounded). A plan starting tomorrow contributes nothing today; a finished plan
    /// contributes nothing at all — the materializer and the reminder set agree because they
    /// both read through here.
    public static func planOccurrences(
        timesJson: String,
        weekdaysJson: String,
        startDay: String,
        endDay: String?,
        from: Int,
        horizonDays: Int,
        zone: TimeZone = .current
    ) -> [Int] {
        let instants = nextOccurrences(
            times: parseTimes(timesJson).map { String(format: "%02d:%02d", $0.hour, $0.minute) },
            weekdays: parseWeekdays(weekdaysJson),
            from: from,
            horizonDays: horizonDays,
            zone: zone
        )
        return instants.filter { ts in
            let day = dayKey(of: ts, zone: zone)
            return day >= startDay && (endDay == nil || day <= endDay!)
        }
    }
}

extension MedicationSchedule.PlanTime: Hashable {}
