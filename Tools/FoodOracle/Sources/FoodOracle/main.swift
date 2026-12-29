import Foundation
import StrandAnalytics
import WhoopStore

// Oracle for specs/032 AC-02: runs the food-log pure twins over a fixed
// fixture spread and prints a canonical line per case. Its stdout is pasted
// verbatim into android/.../FoodSwiftOracleTest.kt — regenerate with
// `swift run`, never edit the Kotlin literal to make it pass.
//
// Dates are constructed in explicit injected zones (GMT, America/New_York for
// the DST spread) so the output is machine-independent. `LogicalDay.date` is
// called with an injected calendar; the `key` lines format the noon-anchored
// result in the same zone — exactly what `LogicalDay.key` emits when the
// device zone IS that zone.

var gmtCal = Calendar(identifier: .gregorian)
gmtCal.timeZone = TimeZone(secondsFromGMT: 0)!
var nyCal = Calendar(identifier: .gregorian)
nyCal.timeZone = TimeZone(identifier: "America/New_York")!

func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0,
        _ cal: Calendar = gmtCal) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}
func epoch(_ d: Date) -> String { String(format: "%.0f", d.timeIntervalSince1970) }
func epoch(_ d: Date?) -> String { d.map(epoch) ?? "nil" }
func f(_ v: Double) -> String { String(format: "%.6f", v) }
func f(_ v: Double?) -> String { v.map { String(format: "%.6f", $0) } ?? "nil" }

func keyOf(_ d: Date, _ cal: Calendar) -> String {
    let p = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
}
// `LogicalDay.key(now)` evaluated as if the device zone were `cal`'s.
func logKey(_ d: Date, _ cal: Calendar) -> String {
    keyOf(LogicalDay.date(d, calendar: cal), cal)
}

// MARK: - LogicalDay.key across the 04:00 boundary (GMT)

for (h, mi) in [(0, 30), (3, 59), (4, 0), (4, 30), (12, 0), (23, 59)] {
    print("key-\(h)h\(String(format: "%02d", mi))m=\(logKey(at(2026, 12, 28, h, mi), gmtCal))")
}

// MARK: - DST spread (America/New_York: spring forward 2026-03-08, fall back 2026-11-01)

for (y, mo, d, h, mi, tag) in [
    (2026, 3, 8, 1, 30, "spring-before"),   // just before the 02:00 skip
    (2026, 3, 8, 3, 30, "spring-after"),    // wall clock is already 03:30
    (2026, 3, 8, 4, 30, "spring-newday"),
    (2026, 11, 1, 1, 30, "fall-before"),    // first 01:30 pass (EDT)
    (2026, 11, 1, 4, 30, "fall-newday"),
] {
    print("key-dst-\(tag)=\(logKey(at(y, mo, d, h, mi, nyCal), nyCal))")
}

// MARK: - moment(onDay:timeOf:)

print("moment-1340=\(epoch(LogicalDay.moment(onDay: "2026-12-28", timeOf: at(2026, 12, 1, 13, 40), calendar: gmtCal)))")
print("moment-0100=\(epoch(LogicalDay.moment(onDay: "2026-12-28", timeOf: at(2026, 12, 1, 1, 0), calendar: gmtCal)))")
print("moment-0359=\(epoch(LogicalDay.moment(onDay: "2026-12-28", timeOf: at(2026, 12, 1, 3, 59), calendar: gmtCal)))")
print("moment-0400=\(epoch(LogicalDay.moment(onDay: "2026-12-28", timeOf: at(2026, 12, 1, 4, 0), calendar: gmtCal)))")
print("moment-badkey=\(epoch(LogicalDay.moment(onDay: "2026-02-30", timeOf: at(2026, 12, 1, 13, 40), calendar: gmtCal)))")
print("moment-shortkey=\(epoch(LogicalDay.moment(onDay: "2026-2-8", timeOf: at(2026, 12, 1, 13, 40), calendar: gmtCal)))")

// MARK: - DayKeyNumbers.of

for key in ["2026-12-28", "2026-02-29", "2024-02-29", "2026-13-01", "2026-00-10",
            "2026-12-32", "2026-2-8", "2026-121-28", "abc", "2026-12", "", "2026-12-28x",
            "2026--28", "0999-01-31"] {
    print("daynum-\(key)=\(DayKeyNumbers.of(key).map(String.init).joined(separator: ";"))")
}

// MARK: - MealKind.around

for (h, mi) in [(3, 59), (4, 0), (9, 15), (10, 29), (10, 30), (10, 59), (11, 0),
                (14, 59), (15, 0), (17, 0), (21, 59), (22, 0), (23, 30), (0, 15)] {
    let label = String(format: "%02d%02d", h, mi)
    print("meal-\(label)=\(FoodLog.MealKind.around(at(2026, 12, 28, h, mi), calendar: gmtCal).rawValue)")
}

// MARK: - meals() grouping

func entry(_ id: String, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int,
           meal: String? = nil, kcal: Double = 100, createdAt: Int = 1,
           proteinG: Double? = nil, carbsG: Double? = nil, fatG: Double? = nil) -> FoodEntry {
    FoodEntry(id: id, deviceId: "mova-food",
              loggedAt: Int(at(y, mo, d, h, mi).timeIntervalSince1970),
              day: "2026-12-28", meal: meal, name: id, kcal: kcal,
              proteinG: proteinG, carbsG: carbsG, fatG: fatG,
              note: nil, origin: "quick", createdAt: createdAt, updatedAt: createdAt)
}

// Two unpicked entries 40 min apart join; a third 50 min later starts a new meal.
let gapJoin = [entry("a", 2026, 12, 28, 9, 0, kcal: 200, proteinG: 10),
               entry("b", 2026, 12, 28, 9, 40, kcal: 300, carbsG: 40),
               entry("c", 2026, 12, 28, 10, 30, kcal: 50)]
print("meals-gapjoin=" + FoodLog.meals(gapJoin, calendar: gmtCal).map {
    "\($0.kind.rawValue)[\($0.entries.map(\.id).joined(separator: "+"))]=\(f($0.totals.kcal)),\(f($0.totals.proteinG)),\(f($0.totals.carbsG)),\(f($0.totals.fatG))"
}.joined(separator: "|"))

// Same picked meal joins across any gap; a different pick splits.
let pickedJoin = [entry("a", 2026, 12, 28, 9, 0, meal: "lunch"),
                  entry("b", 2026, 12, 28, 12, 0, meal: "lunch"),
                  entry("c", 2026, 12, 28, 12, 10, meal: "dinner")]
print("meals-pickedjoin=" + FoodLog.meals(pickedJoin, calendar: gmtCal).map {
    "\($0.kind.rawValue)[\($0.entries.map(\.id).joined(separator: "+"))]"
}.joined(separator: "|"))

// A picked entry never joins an unpicked run even inside the gap.
let pickedVsUnpicked = [entry("a", 2026, 12, 28, 9, 0),
                        entry("b", 2026, 12, 28, 9, 10, meal: "breakfast"),
                        entry("c", 2026, 12, 28, 9, 20)]
print("meals-mixed=" + FoodLog.meals(pickedVsUnpicked, calendar: gmtCal).map {
    "\($0.kind.rawValue)[\($0.entries.map(\.id).joined(separator: "+"))]"
}.joined(separator: "|"))

// Unpicked entries arriving out of order sort into eating order first.
let unordered = [entry("c", 2026, 12, 28, 13, 0, createdAt: 3),
                 entry("a", 2026, 12, 28, 12, 0, createdAt: 1),
                 entry("b", 2026, 12, 28, 12, 30, createdAt: 2)]
print("meals-unordered=" + FoodLog.meals(unordered, calendar: gmtCal).map {
    "\($0.kind.rawValue)[\($0.entries.map(\.id).joined(separator: "+"))]"
}.joined(separator: "|"))

// MARK: - FoodTotals.sum

let sumAll = FoodLog.FoodTotals.sum([
    entry("a", 2026, 12, 28, 9, 0, kcal: 240, proteinG: 12, carbsG: 30, fatG: 8),
    entry("b", 2026, 12, 28, 13, 0, kcal: 600, proteinG: nil, carbsG: nil, fatG: nil),
    entry("c", 2026, 12, 28, 20, 0, kcal: 0),
])
print("sum-mixed=\(f(sumAll.kcal)),\(f(sumAll.proteinG)),\(f(sumAll.carbsG)),\(f(sumAll.fatG))")

// MARK: - quickEntry / edited

let quick = FoodLog.quickEntry(name: "Canteen", kcal: 600, at: at(2026, 12, 28, 0, 30),
                               meal: nil, note: "off-menu", id: "q1",
                               now: at(2026, 12, 28, 15, 0), calendar: gmtCal)
print("quick=\(quick.id),\(quick.day),\(quick.loggedAt),\(f(quick.kcal)),\(quick.meal ?? "nil"),\(quick.note ?? "nil"),\(quick.origin),\(quick.createdAt)")

// An edit that moves `at` across the 04:00 boundary re-stamps the logical day.
let moved = FoodLog.edited(quick, at: at(2026, 12, 29, 3, 30), now: at(2026, 12, 29, 8, 0),
                           calendar: gmtCal)
print("edited-moved=\(moved.day),\(moved.loggedAt),\(moved.updatedAt),\(moved.createdAt)")
let cleared = FoodLog.edited(quick, meal: .some(.lunch), note: .some(nil),
                             now: at(2026, 12, 29, 8, 0), calendar: gmtCal)
print("edited-cleared=\(cleared.note ?? "nil"),\(cleared.meal ?? "nil"),\(cleared.day)")
let untouched = FoodLog.edited(quick, now: at(2026, 12, 29, 8, 0), calendar: gmtCal)
print("edited-keep=\(untouched.day),\(untouched.meal ?? "nil"),\(untouched.note ?? "nil")")
