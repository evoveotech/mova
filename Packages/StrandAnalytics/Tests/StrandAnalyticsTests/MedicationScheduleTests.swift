import XCTest
@testable import StrandAnalytics

/// Spec 044 / AC-02 (mirror direction): the SAME literals the Kotlin
/// `MedicationScheduleTest` asserts against `Tools/MedScheduleOracle` stdout — so the Swift
/// twin can't drift either (the oracle only guards Swift→Kotlin).
final class MedicationScheduleTests: XCTestCase {

    private struct Fixture {
        let label: String
        let timesJson: String
        let weekdaysJson: String
        let startDay: String
        let endDay: String?
        let zone: String
        let from: Int
        let horizon: Int
    }

    private func render(_ f: Fixture) -> String {
        let occ = MedicationSchedule.planOccurrences(
            timesJson: f.timesJson, weekdaysJson: f.weekdaysJson,
            startDay: f.startDay, endDay: f.endDay,
            from: f.from, horizonDays: f.horizon,
            zone: TimeZone(identifier: f.zone)!
        ).map { String($0) }.joined(separator: ",")
        return "\(f.label)|times=\(f.timesJson)|wd=\(f.weekdaysJson)|start=\(f.startDay)" +
            "|end=\(f.endDay ?? "-")|zone=\(f.zone)|from=\(f.from)|horizon=\(f.horizon)" +
            "|occurrences=\(occ)"
    }

    private let fixtures: [Fixture] = [
        .init(label: "everyday-two-times", timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736078400, horizon: 3),
        .init(label: "weekday-mwf", timesJson: "[\"07:30\"]", weekdaysJson: "[1,3,5]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736121600, horizon: 8),
        .init(label: "from-midday", timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736164800, horizon: 2),
        .init(label: "dst-spring-ny", timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
              startDay: "2025-03-01", endDay: nil, zone: "America/New_York", from: 1741453200, horizon: 3),
        .init(label: "dst-fall-ny", timesJson: "[\"08:00\"]", weekdaysJson: "[]",
              startDay: "2025-10-25", endDay: nil, zone: "America/New_York", from: 1762012800, horizon: 3),
        .init(label: "bounded-plan", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
              startDay: "2025-01-10", endDay: "2025-01-12", zone: "UTC", from: 1736121600, horizon: 10),
        .init(label: "starts-tomorrow", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
              startDay: "2025-01-08", endDay: nil, zone: "UTC", from: 1736121600, horizon: 3),
        .init(label: "ended-plan", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
              startDay: "2024-12-01", endDay: "2025-01-05", zone: "UTC", from: 1736121600, horizon: 3),
        .init(label: "malformed-times", timesJson: "not json", weekdaysJson: "[]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736121600, horizon: 2),
        .init(label: "bad-times-filtered", timesJson: "[\"08:00\",\"8:00\",\"25:00\",\"12:60\",\" 09:00\"]",
              weekdaysJson: "[]", startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736121600, horizon: 2),
        .init(label: "weekday-garbage", timesJson: "[\"09:00\"]", weekdaysJson: "[true,1,9,-2]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736121600, horizon: 8),
        .init(label: "sunday-only", timesJson: "[\"10:00\"]", weekdaysJson: "[7]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736121600, horizon: 10),
        .init(label: "year-boundary", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
              startDay: "2024-12-30", endDay: nil, zone: "UTC", from: 1735560000, horizon: 4),
        .init(label: "leap-day", timesJson: "[\"09:00\"]", weekdaysJson: "[]",
              startDay: "2024-02-28", endDay: nil, zone: "UTC", from: 1709121600, horizon: 3),
        .init(label: "minute-edge", timesJson: "[\"00:00\",\"23:59\"]", weekdaysJson: "[]",
              startDay: "2025-01-06", endDay: nil, zone: "UTC", from: 1736121600, horizon: 2),
        .init(label: "tokyo-weekends", timesJson: "[\"21:00\"]", weekdaysJson: "[6,7]",
              startDay: "2025-01-06", endDay: nil, zone: "Asia/Tokyo", from: 1736089200, horizon: 9),
    ]

    // The SAME block `MedicationScheduleTest.kt` pins — Tools/MedScheduleOracle stdout.
    private let expected = """
everyday-two-times|times=["08:00","20:00"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736078400|horizon=3|occurrences=1736150400,1736193600,1736236800,1736280000
weekday-mwf|times=["07:30"]|wd=[1,3,5]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=8|occurrences=1736148600,1736321400,1736494200,1736753400
from-midday|times=["08:00","20:00"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736164800|horizon=2|occurrences=1736193600,1736236800,1736280000
dst-spring-ny|times=["08:00","20:00"]|wd=[]|start=2025-03-01|end=-|zone=America/New_York|from=1741453200|horizon=3|occurrences=1741482000,1741521600,1741564800,1741608000,1741651200
dst-fall-ny|times=["08:00"]|wd=[]|start=2025-10-25|end=-|zone=America/New_York|from=1762012800|horizon=3|occurrences=1762088400,1762174800
bounded-plan|times=["09:00"]|wd=[]|start=2025-01-10|end=2025-01-12|zone=UTC|from=1736121600|horizon=10|occurrences=1736499600,1736586000,1736672400
starts-tomorrow|times=["09:00"]|wd=[]|start=2025-01-08|end=-|zone=UTC|from=1736121600|horizon=3|occurrences=1736326800
ended-plan|times=["09:00"]|wd=[]|start=2024-12-01|end=2025-01-05|zone=UTC|from=1736121600|horizon=3|occurrences=
malformed-times|times=not json|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=2|occurrences=
bad-times-filtered|times=["08:00","8:00","25:00","12:60"," 09:00"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=2|occurrences=1736150400,1736236800
weekday-garbage|times=["09:00"]|wd=[true,1,9,-2]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=8|occurrences=1736154000,1736758800
sunday-only|times=["10:00"]|wd=[7]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=10|occurrences=1736676000
year-boundary|times=["09:00"]|wd=[]|start=2024-12-30|end=-|zone=UTC|from=1735560000|horizon=4|occurrences=1735635600,1735722000,1735808400
leap-day|times=["09:00"]|wd=[]|start=2024-02-28|end=-|zone=UTC|from=1709121600|horizon=3|occurrences=1709197200,1709283600
minute-edge|times=["00:00","23:59"]|wd=[]|start=2025-01-06|end=-|zone=UTC|from=1736121600|horizon=2|occurrences=1736207940,1736208000,1736294340
tokyo-weekends|times=["21:00"]|wd=[6,7]|start=2025-01-06|end=-|zone=Asia/Tokyo|from=1736089200|horizon=9|occurrences=1736596800,1736683200
"""

    func testOracleFixtureMatrixIsByteIdentical() {
        let actual = fixtures.map(render).joined(separator: "\n")
        XCTAssertEqual(actual, expected)
    }

    func testParseHHMMAcceptsStrictShapeOnly() {
        XCTAssertEqual(MedicationSchedule.parseHHMM("08:00"), .init(hour: 8, minute: 0))
        XCTAssertEqual(MedicationSchedule.parseHHMM("00:00"), .init(hour: 0, minute: 0))
        XCTAssertEqual(MedicationSchedule.parseHHMM("23:59"), .init(hour: 23, minute: 59))
        for bad in ["8:00", " 08:00", "24:00", "12:60", "08:0", "0800", "8:0a", ""] {
            XCTAssertNil(MedicationSchedule.parseHHMM(bad), bad)
        }
    }

    func testIsoWeekdayMapsCalendarToIso() {
        XCTAssertEqual(MedicationSchedule.isoWeekday(fromCalendarWeekday: 1), 7)
        XCTAssertEqual(MedicationSchedule.isoWeekday(fromCalendarWeekday: 2), 1)
        XCTAssertEqual(MedicationSchedule.isoWeekday(fromCalendarWeekday: 7), 6)
    }
}
