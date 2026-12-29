import XCTest
import Foundation
@testable import StrandAnalytics
import WhoopStore

/// Mirror of `FoodSwiftOracleTest` (Android): pins `LogicalDay`, `DayKeyNumbers` and `FoodLog`
/// against the same canonical `Tools/FoodOracle` output. The expected block is the verbatim
/// stdout of `cd Tools/FoodOracle && swift run` — regenerate from the tool, never hand-edit.
/// Spec 032 AC-02: this direction stops the Swift side drifting after the oracle is written.
final class FoodLogTests: XCTestCase {

    private let gmt = TimeZone(identifier: "GMT")!
    private let ny = TimeZone(identifier: "America/New_York")!

    private func cal(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0,
                    zone: TimeZone? = nil) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone ?? gmt
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private func epoch(_ d: Date?) -> String {
        guard let d else { return "nil" }
        return String(format: "%.0f", d.timeIntervalSince1970)
    }

    private func f(_ v: Double?) -> String {
        guard let v else { return "nil" }
        return String(format: "%.6f", v)
    }

    private func keyOf(_ d: Date, zone: TimeZone) -> String {
        let parts = cal(zone).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private func entry(_ id: String, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int,
                       meal: String? = nil, kcal: Double = 100, createdAt: Int = 1,
                       proteinG: Double? = nil, carbsG: Double? = nil,
                       fatG: Double? = nil) -> FoodEntry {
        FoodEntry(id: id, deviceId: "mova-food",
                  loggedAt: Int(at(y, mo, d, h, mi).timeIntervalSince1970),
                  day: "2026-12-28", meal: meal, name: id, kcal: kcal,
                  proteinG: proteinG, carbsG: carbsG, fatG: fatG,
                  origin: "quick", createdAt: createdAt, updatedAt: createdAt)
    }

    private func describeMeals(_ entries: [FoodEntry]) -> String {
        FoodLog.meals(entries, calendar: cal(gmt)).map {
            "\($0.kind.rawValue)[\($0.entries.map(\.id).joined(separator: "+"))]=" +
            "\(f($0.totals.kcal)),\(f($0.totals.proteinG)),\(f($0.totals.carbsG)),\(f($0.totals.fatG))"
        }.joined(separator: "|")
    }

    private func describeMealsKindOnly(_ entries: [FoodEntry]) -> String {
        FoodLog.meals(entries, calendar: cal(gmt)).map {
            "\($0.kind.rawValue)[\($0.entries.map(\.id).joined(separator: "+"))]"
        }.joined(separator: "|")
    }

    private func actual() -> String {
        var out = ""

        // LogicalDay.key across the 04:00 boundary (GMT)
        for (h, mi) in [(0, 30), (3, 59), (4, 0), (4, 30), (12, 0), (23, 59)] {
            out += "key-\(h)h\(String(format: "%02d", mi))m=" +
                LogicalDay.key(at(2026, 12, 28, h, mi), calendar: cal(gmt)) + "\n"
        }

        // DST spread (America/New_York: spring forward 2026-03-08, fall back 2026-11-01)
        for (y, mo, d, h, mi, tag) in [
            (2026, 3, 8, 1, 30, "spring-before"),
            (2026, 3, 8, 3, 30, "spring-after"),
            (2026, 3, 8, 4, 30, "spring-newday"),
            (2026, 11, 1, 1, 30, "fall-before"),
            (2026, 11, 1, 4, 30, "fall-newday"),
        ] {
            out += "key-dst-\(tag)=" +
                LogicalDay.key(at(y, mo, d, h, mi, zone: ny), calendar: cal(ny)) + "\n"
        }

        // moment(onDay:timeOf:)
        out += "moment-1340=" + epoch(LogicalDay.moment(onDay: "2026-12-28",
            timeOf: at(2026, 12, 1, 13, 40), calendar: cal(gmt))) + "\n"
        out += "moment-0100=" + epoch(LogicalDay.moment(onDay: "2026-12-28",
            timeOf: at(2026, 12, 1, 1, 0), calendar: cal(gmt))) + "\n"
        out += "moment-0359=" + epoch(LogicalDay.moment(onDay: "2026-12-28",
            timeOf: at(2026, 12, 1, 3, 59), calendar: cal(gmt))) + "\n"
        out += "moment-0400=" + epoch(LogicalDay.moment(onDay: "2026-12-28",
            timeOf: at(2026, 12, 1, 4, 0), calendar: cal(gmt))) + "\n"
        out += "moment-badkey=" + epoch(LogicalDay.moment(onDay: "2026-02-30",
            timeOf: at(2026, 12, 1, 13, 40), calendar: cal(gmt))) + "\n"
        out += "moment-shortkey=" + epoch(LogicalDay.moment(onDay: "2026-2-8",
            timeOf: at(2026, 12, 1, 13, 40), calendar: cal(gmt))) + "\n"

        // DayKeyNumbers.of
        for key in ["2026-12-28", "2026-02-29", "2024-02-29", "2026-13-01", "2026-00-10",
                    "2026-12-32", "2026-2-8", "2026-121-28", "abc", "2026-12", "", "2026-12-28x",
                    "2026--28", "0999-01-31"] {
            out += "daynum-\(key)=" + DayKeyNumbers.of(key).map(String.init)
                .joined(separator: ";") + "\n"
        }

        // MealKind.around
        for (h, mi) in [(3, 59), (4, 0), (9, 15), (10, 29), (10, 30), (10, 59), (11, 0),
                        (14, 59), (15, 0), (17, 0), (21, 59), (22, 0), (23, 30), (0, 15)] {
            let label = String(format: "%02d%02d", h, mi)
            out += "meal-\(label)=" +
                FoodLog.MealKind.around(at(2026, 12, 28, h, mi), calendar: cal(gmt)).rawValue + "\n"
        }

        // meals() grouping
        let gapJoin = [
            entry("a", 2026, 12, 28, 9, 0, kcal: 200, proteinG: 10),
            entry("b", 2026, 12, 28, 9, 40, kcal: 300, carbsG: 40),
            entry("c", 2026, 12, 28, 10, 30, kcal: 50),
        ]
        out += "meals-gapjoin=" + describeMeals(gapJoin) + "\n"

        let pickedJoin = [
            entry("a", 2026, 12, 28, 9, 0, meal: "lunch"),
            entry("b", 2026, 12, 28, 12, 0, meal: "lunch"),
            entry("c", 2026, 12, 28, 12, 10, meal: "dinner"),
        ]
        out += "meals-pickedjoin=" + describeMealsKindOnly(pickedJoin) + "\n"

        let pickedVsUnpicked = [
            entry("a", 2026, 12, 28, 9, 0),
            entry("b", 2026, 12, 28, 9, 10, meal: "breakfast"),
            entry("c", 2026, 12, 28, 9, 20),
        ]
        out += "meals-mixed=" + describeMealsKindOnly(pickedVsUnpicked) + "\n"

        let unordered = [
            entry("c", 2026, 12, 28, 13, 0, createdAt: 3),
            entry("a", 2026, 12, 28, 12, 0, createdAt: 1),
            entry("b", 2026, 12, 28, 12, 30, createdAt: 2),
        ]
        out += "meals-unordered=" + describeMealsKindOnly(unordered) + "\n"

        // FoodTotals.sum
        let sumAll = FoodLog.FoodTotals.sum([
            entry("a", 2026, 12, 28, 9, 0, kcal: 240, proteinG: 12, carbsG: 30, fatG: 8),
            entry("b", 2026, 12, 28, 13, 0, kcal: 600),
            entry("c", 2026, 12, 28, 20, 0, kcal: 0),
        ])
        out += "sum-mixed=\(f(sumAll.kcal)),\(f(sumAll.proteinG)),\(f(sumAll.carbsG)),\(f(sumAll.fatG))\n"

        // quickEntry / edited
        let quick = FoodLog.quickEntry(name: "Canteen", kcal: 600,
            at: at(2026, 12, 28, 0, 30), note: "off-menu", id: "q1",
            now: at(2026, 12, 28, 15, 0), calendar: cal(gmt))
        out += "quick=\(quick.id),\(quick.day),\(quick.loggedAt),\(f(quick.kcal))," +
            "\(quick.meal ?? "nil"),\(quick.note ?? "nil"),\(quick.origin),\(quick.createdAt)\n"

        let moved = FoodLog.edited(quick, at: at(2026, 12, 29, 3, 30),
            now: at(2026, 12, 29, 8, 0), calendar: cal(gmt))
        out += "edited-moved=\(moved.day),\(moved.loggedAt),\(moved.updatedAt),\(moved.createdAt)\n"
        let cleared = FoodLog.edited(quick, meal: .some(.lunch), note: .some(nil),
            now: at(2026, 12, 29, 8, 0), calendar: cal(gmt))
        out += "edited-cleared=\(cleared.note ?? "nil"),\(cleared.meal ?? "nil"),\(cleared.day)\n"
        let untouched = FoodLog.edited(quick, now: at(2026, 12, 29, 8, 0), calendar: cal(gmt))
        out += "edited-keep=\(untouched.day),\(untouched.meal ?? "nil"),\(untouched.note ?? "nil")\n"

        return out
    }

    func testFoodTwinsMatchKotlinOracle() {
        let expected = """
key-0h30m=2026-12-27
key-3h59m=2026-12-27
key-4h00m=2026-12-28
key-4h30m=2026-12-28
key-12h00m=2026-12-28
key-23h59m=2026-12-28
key-dst-spring-before=2026-03-07
key-dst-spring-after=2026-03-07
key-dst-spring-newday=2026-03-08
key-dst-fall-before=2026-10-31
key-dst-fall-newday=2026-11-01
moment-1340=1798465200
moment-0100=1798506000
moment-0359=1798516740
moment-0400=1798430400
moment-badkey=nil
moment-shortkey=1770558000
daynum-2026-12-28=2026;12;28
daynum-2026-02-29=
daynum-2024-02-29=2024;2;29
daynum-2026-13-01=
daynum-2026-00-10=
daynum-2026-12-32=
daynum-2026-2-8=2026;2;8
daynum-2026-121-28=
daynum-abc=
daynum-2026-12=
daynum-=
daynum-2026-12-28x=
daynum-2026--28=
daynum-0999-01-31=999;1;31
meal-0359=snack
meal-0400=breakfast
meal-0915=breakfast
meal-1029=breakfast
meal-1030=snack
meal-1059=snack
meal-1100=lunch
meal-1459=lunch
meal-1500=snack
meal-1700=dinner
meal-2159=dinner
meal-2200=snack
meal-2330=snack
meal-0015=snack
meals-gapjoin=breakfast[a+b]=500.000000,10.000000,40.000000,nil|snack[c]=50.000000,nil,nil,nil
meals-pickedjoin=lunch[a+b]|dinner[c]
meals-mixed=breakfast[a]|breakfast[b]|breakfast[c]
meals-unordered=lunch[a+b+c]
sum-mixed=840.000000,12.000000,30.000000,8.000000
quick=q1,2026-12-27,1798417800,600.000000,nil,off-menu,quick,1798470000
edited-moved=2026-12-28,1798515000,1798531200,1798470000
edited-cleared=nil,lunch,2026-12-27
edited-keep=2026-12-27,nil,off-menu

"""
        XCTAssertEqual(expected, actual())
    }
}
