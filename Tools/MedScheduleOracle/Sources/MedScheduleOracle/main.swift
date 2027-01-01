import Foundation
import StrandAnalytics

// Spec-044 parity oracle: one canonical line per fixture —
// `label|times=…|wd=…|start=…|end=…|zone=…|from=…|horizon=…|occurrences=csv`.
// Fixtures carry wall-clock `from` strings ("YYYY-MM-DDTHH:MM" read in the named zone) so the
// matrix is readable AND machine-independent — the Kotlin test passes the same zone ids.

struct Fixture {
    let label: String
    let timesJson: String
    let weekdaysJson: String
    let startDay: String
    let endDay: String?     // nil = "-"
    let zone: String
    let fromWall: String    // "YYYY-MM-DDTHH:MM" in `zone`
    let horizon: Int
}

func ts(_ wall: String, zone: String) -> Int {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: zone)!
    var c = DateComponents()
    c.year = Int(wall.prefix(4)); c.month = Int(wall.dropFirst(5).prefix(2))
    c.day = Int(wall.dropFirst(8).prefix(2)); c.hour = Int(wall.dropFirst(11).prefix(2))
    c.minute = Int(wall.dropFirst(14).prefix(2)); c.second = 0
    return Int(cal.date(from: c)!.timeIntervalSince1970)
}

let fixtures: [Fixture] = [
    // everyday plan, two times
    Fixture(label: "everyday-two-times", timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-05T12:00", horizon: 3),
    // Mon/Wed/Fri only (ISO 1,3,5)
    Fixture(label: "weekday-mwf", timesJson: "[\"07:30\"]", weekdaysJson: "[1,3,5]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 8),
    // `from` mid-day: day-0's earlier times drop out
    Fixture(label: "from-midday", timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T12:00", horizon: 2),
    // DST spring-forward week (America/New_York, 2025-03-09): same "08:00" wall time,
    // different unix second across the boundary
    Fixture(label: "dst-spring-ny", timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
            startDay: "2025-03-01", endDay: nil, zone: "America/New_York",
            fromWall: "2025-03-08T12:00", horizon: 3),
    // DST fall-back week (America/New_York, 2025-11-02)
    Fixture(label: "dst-fall-ny", timesJson: "[\"08:00\"]", weekdaysJson: "[]",
            startDay: "2025-10-25", endDay: nil, zone: "America/New_York",
            fromWall: "2025-11-01T12:00", horizon: 3),
    // bounded plan: only instants inside [startDay, endDay] survive the clip
    Fixture(label: "bounded-plan", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
            startDay: "2025-01-10", endDay: "2025-01-12", zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 10),
    // plan starting tomorrow contributes nothing today
    Fixture(label: "starts-tomorrow", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
            startDay: "2025-01-08", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 3),
    // finished plan contributes nothing at all
    Fixture(label: "ended-plan", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
            startDay: "2024-12-01", endDay: "2025-01-05", zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 3),
    // malformed timesJson → nothing to schedule
    Fixture(label: "malformed-times", timesJson: "not json", weekdaysJson: "[]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 2),
    // only valid "HH:MM" entries survive: "8:00", "25:00", "12:60", " 09:00" all rejected
    Fixture(label: "bad-times-filtered", timesJson: "[\"08:00\",\"8:00\",\"25:00\",\"12:60\",\" 09:00\"]",
            weekdaysJson: "[]", startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 2),
    // weekday garbage filtered to valid ISO numbers only ([true,1,9,-2] → Mondays)
    Fixture(label: "weekday-garbage", timesJson: "[\"09:00\"]", weekdaysJson: "[true,1,9,-2]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 8),
    // Sunday-only (ISO 7) — different mapping from Foundation's 1=Sunday
    Fixture(label: "sunday-only", timesJson: "[\"10:00\"]", weekdaysJson: "[7]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 10),
    // year boundary crossing
    Fixture(label: "year-boundary", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
            startDay: "2024-12-30", endDay: nil, zone: "UTC",
            fromWall: "2024-12-30T12:00", horizon: 4),
    // leap day crossing
    Fixture(label: "leap-day", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
            startDay: "2024-02-28", endDay: nil, zone: "UTC",
            fromWall: "2024-02-28T12:00", horizon: 3),
    // midnight + last-minute-of-day times
    Fixture(label: "minute-edge", timesJson: "[\"00:00\",\"23:59\"]", weekdaysJson: "[]",
            startDay: "2025-01-06", endDay: nil, zone: "UTC",
            fromWall: "2025-01-06T00:00", horizon: 2),
    // non-UTC zone with weekday filter (Tokyo — no DST)
    Fixture(label: "tokyo-weekends", timesJson: "[\"21:00\"]", weekdaysJson: "[6,7]",
            startDay: "2025-01-06", endDay: nil, zone: "Asia/Tokyo",
            fromWall: "2025-01-06T00:00", horizon: 9),
]

for f in fixtures {
    let zone = TimeZone(identifier: f.zone)!
    let from = ts(f.fromWall, zone: f.zone)
    let occ = MedicationSchedule.planOccurrences(
        timesJson: f.timesJson, weekdaysJson: f.weekdaysJson,
        startDay: f.startDay, endDay: f.endDay,
        from: from, horizonDays: f.horizon, zone: zone
    )
    let list = occ.map { String($0) }.joined(separator: ",")
    print("\(f.label)|times=\(f.timesJson)|wd=\(f.weekdaysJson)|start=\(f.startDay)|end=\(f.endDay ?? "-")|zone=\(f.zone)|from=\(from)|horizon=\(f.horizon)|occurrences=\(list)")
}
