import Foundation
import WhoopStore

/// The logical day: the calendar date of `now`, or the date before while the local clock reads earlier than the
/// rollover hour, so the small hours after midnight still read as the day before (fork #144). The ONE definition
/// of MOVA's food day boundary: every "which day does this entry belong to" for `foodEntry` goes through here.
///
/// Kotlin twin: `com.mova.analytics.LogicalDay`. Fork source: `LogicalDay.swift` (StrandCore).
public enum LogicalDay {
    /// The hour the LOGICAL day rolls (04:00 local). Between midnight and this hour, the day before still reads.
    /// Kotlin twin: `LogicalDay.ROLLOVER_HOUR`.
    public static let rolloverHour = 4

    /// The logical day of `now`, as noon of that day in `calendar`'s zone. Read only its calendar date
    /// (`WhoopStore.localDayKey`, `startOfDay`, `date(byAdding: .day, ...)`), never its time.
    ///
    /// The boundary is the local wall clock, not elapsed time: subtracting four hours of seconds put 04:00-05:00
    /// on a spring-forward day on the day before, and 03:00-04:00 on a fall-back day on the new day. Noon is the
    /// anchor because daylight-saving changes happen overnight, so noon is hours from the nearest one and a
    /// one-hour shift around it stays on the same date.
    /// Kotlin twin: `LogicalDay.date`.
    public static func date(_ now: Date, rolloverHour: Int = rolloverHour, calendar: Calendar = .current) -> Date {
        let dayStart = calendar.startOfDay(for: now)
        let logicalStart = calendar.component(.hour, from: now) < rolloverHour
            ? calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
            : dayStart
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: logicalStart) ?? logicalStart
    }

    /// `yyyy-MM-dd` key for the logical day of `now`. Also the day a logged entry belongs to: a bite at 01:30
    /// counts to the evening before, one at 04:30 to the new day.
    /// Kotlin twin: `LogicalDay.key`.
    public static func key(_ now: Date, rolloverHour: Int = rolloverHour,
                           calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents(
            [.year, .month, .day],
            from: date(now, rolloverHour: rolloverHour, calendar: calendar))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The moment with `time`'s clock time that belongs to the logical day `day`: a clock time before the rollover
    /// lies on the calendar date after `day`. A time picked onto a day stays on that day this way, where
    /// "01:00 on the 3rd" would otherwise belong to the 2nd. Nil for a key that is not a day.
    /// Kotlin twin: `LogicalDay.moment`.
    public static func moment(onDay day: String, timeOf time: Date, calendar: Calendar = .current,
                              rolloverHour: Int = rolloverHour) -> Date? {
        let parts = DayKeyNumbers.of(day)
        guard parts.count == 3 else { return nil }
        let clock = calendar.dateComponents([.hour, .minute, .second], from: time)
        let hour = clock.hour ?? 12
        guard let base = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let date = hour < rolloverHour ? calendar.date(byAdding: .day, value: 1, to: base) : base else { return nil }
        return calendar.date(bySettingHour: hour, minute: clock.minute ?? 0, second: clock.second ?? 0, of: date)
    }
}

/// The one reading of a `yyyy-MM-dd` day key into its numbers — a month outside 1 to 12, a day past the month's
/// end, a fourth field or a field of the wrong length gives no numbers at all (empty array, not nil, keeps every
/// caller's `parts.count == 3` the one check). Kotlin twin: `com.mova.analytics.DayKeyNumbers`.
public enum DayKeyNumbers {
    /// `[year, month, day]` of a real Gregorian day, or an empty array for anything else.
    /// Kotlin twin: `DayKeyNumbers.of`.
    public static func of(_ key: some StringProtocol) -> [Int] {
        let fields = key.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3,
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }),
              fields[0].count == 4, fields[1].count <= 2, fields[2].count <= 2,
              let year = Int(fields[0]), let month = Int(fields[1]), let day = Int(fields[2]),
              (1...9999).contains(year), (1...12).contains(month),
              day >= 1, day <= daysIn(month: month, year: year)
        else { return [] }
        return [year, month, day]
    }

    /// Days in a Gregorian month, leap years included. Kotlin twin: `DayKeyNumbers.daysIn`.
    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) && isASCII }
}
