import Foundation
import StrandAnalytics
import WhoopStore

// Oracle for specs/031 AC-02: runs the weight-series pure twins over a fixed
// fixture spread and prints a canonical line per case. Its stdout is pasted
// verbatim into android/.../WeightSeriesSwiftOracleTest.kt — regenerate with
// `swift run`, never edit the Kotlin literal to make it pass.
//
// All dates are UTC epoch seconds; `WeightSeries.date(forDay:)` is called with
// an explicit GMT zone so the output is machine-independent.

let zone = TimeZone(secondsFromGMT: 0)!
var cal = Calendar(identifier: .gregorian); cal.timeZone = zone

func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}
func epoch(_ d: Date) -> String { String(format: "%.0f", d.timeIntervalSince1970) }
func f(_ v: Double) -> String { String(format: "%.6f", v) }
func f(_ v: Double?) -> String { v.map { String(format: "%.6f", $0) } ?? "nil" }

func dayKey(_ d: Date) -> String {
    let p = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
}

// MARK: - merge / mergeEntries

let importedDays: [(day: String, value: Double)] = [
    ("2026-12-01", 82.40), ("2026-12-02", 82.10), ("2026-12-03", 81.95),
    ("2026-12-05", 81.70), ("2026-12-06", 81.60),
]
let manualDays: [(day: String, value: Double)] = [
    ("2026-12-02", 82.55), ("2026-12-05", 81.20), ("2026-12-07", 81.05),
]

print("merge=" + WeightSeries.merge(manual: manualDays, imported: importedDays)
    .map { "\($0.day):\(f($0.value)):\($0.source)" }.joined(separator: ","))

let manualRows: [BodyWeightRow] = [
    BodyWeightRow(id: "m-a", deviceId: "mova-weight", day: "2026-12-02",
                  takenAt: Int(at(2026, 12, 2, 7, 30).timeIntervalSince1970),
                  weightKg: 82.55, source: "manual", note: nil),
    BodyWeightRow(id: "m-b", deviceId: "mova-weight", day: "2026-12-02",
                  takenAt: Int(at(2026, 12, 2, 21, 10).timeIntervalSince1970),
                  weightKg: 83.10, source: "manual", note: "evening"),
    BodyWeightRow(id: "m-c", deviceId: "mova-weight", day: "2026-12-05",
                  takenAt: Int(at(2026, 12, 5, 6, 55).timeIntervalSince1970),
                  weightKg: 81.20, source: "manual", note: nil,
                  waterMark: .saltyOrParty),
]
print("mergeEntries=" + WeightSeries.mergeEntries(manual: manualRows, imported: importedDays)
    .map { e in
        "\(e.day):\(f(e.value)):\(e.source):\(e.id):\(e.takenAt.map { String(format: "%.0f", $0.timeIntervalSince1970) } ?? "nil"):\(e.note ?? "nil"):\(e.waterMark?.rawValue ?? "nil"):\(e.isEditable)"
    }.joined(separator: ","))

// MARK: - GoalMeasure folds

print("fold-flat=" + GoalMeasure
    .smoothedSeries([80, 80, 80, 80], cfg: GoalMeasure.weightTrend)
    .map(f).joined(separator: ","))

let gappy: [(date: Date, value: Double)] = [
    (at(2026, 10, 1), 85.0), (at(2026, 10, 8), 84.6), (at(2026, 10, 22), 83.9),
    (at(2026, 11, 3), 83.4), (at(2026, 11, 4), 84.1), (at(2026, 12, 1), 82.0),
]
print("fold-gappy=" + GoalMeasure.smoothedSeries(dated: gappy, cfg: GoalMeasure.weightTrend)
    .map(f).joined(separator: ","))

print("fold-garbage=" + GoalMeasure
    .smoothedSeries([80.0, 0.0, 500.0, 79.8, .infinity], cfg: GoalMeasure.weightTrend)
    .map(f).joined(separator: ","))

// MARK: - observedRatePerDay

func sample(_ d: Date, _ v: Double) -> GoalMilestones.Sample {
    GoalMilestones.Sample(date: d, value: v)
}
let rateNow = at(2026, 12, 20)
let fitted = (0..<20).map { i in sample(at(2026, 12, 1).addingTimeInterval(Double(i) * 86_400), 82.0 - 0.12 * Double(i)) }
print("rate-fitted=" + f(GoalMilestones.observedRatePerDay(series: fitted, now: rateNow)))
print("rate-sparse=" + f(GoalMilestones.observedRatePerDay(
    series: [sample(at(2026, 12, 1), 80), sample(at(2026, 12, 10), 79.5)], now: rateNow)))
print("rate-shorts pan=" + f(GoalMilestones.observedRatePerDay(
    series: (0..<10).map { i in sample(at(2026, 12, 19).addingTimeInterval(Double(i) * 86_400), 80) },
    now: rateNow)))

// MARK: - summarize / smoothedSeries / displayWeight

var weighIns: [(date: Date, value: Double)] = []
for i in 0..<35 {
    let d = at(2026, 11, 15).addingTimeInterval(Double(i) * 86_400)
    weighIns.append((d, 82.0 - 0.14 * Double(i) + 0.6 * sin(Double(i) * 1.7)))
}
weighIns.append((at(2026, 12, 5), 120.0))   // plausible but spiky — folds (bounds reject only impossible)
weighIns.append((at(2026, 12, 6), 0.0))     // garbage — dropped

func describe(_ s: WeightTrendSummary?) -> String {
    guard let s else { return "nil" }
    return "latest=\(f(s.latestKg))@\(epoch(s.latestAt)),trend=\(f(s.trendKg)),reliable=\(s.isTrendReliable),d7=\(f(s.change7dKg)),d30=\(f(s.change30dKg)),rateWk=\(f(s.ratePerWeekKg)),n=\(s.readingCount)"
}

let now = at(2026, 12, 20)
let full = WeightTrendSummary.summarize(weighIns, now: now)
print("summary-full=\(describe(full))")

let sparse = WeightTrendSummary.summarize(
    [(at(2026, 12, 18), 80.0), (at(2026, 12, 19), 80.2), (at(2026, 12, 20), 80.1)], now: now)
print("summary-sparse=\(describe(sparse))")
print("summary-empty=\(describe(WeightTrendSummary.summarize([], now: now)))")
print("summary-allbad=\(describe(WeightTrendSummary.summarize([(now, 0.0), (now, 600.0)], now: now)))")

print("smoothed=" + WeightTrendSummary.smoothedSeries(weighIns)
    .map { "\(dayKey($0.date)):\(f($0.value))" }.joined(separator: ","))

func describe(_ r: (kg: Double, tier: WeightDisplayTier)) -> String { "\(f(r.kg)):\(r.tier)" }
func describe(_ r: (kg: Double, at: Date?, tier: WeightDisplayTier)) -> String {
    "\(f(r.kg))@\(r.at.map(epoch) ?? "nil"):\(r.tier)"
}

print("display-trend=" + describe(WeightSeries.displayWeight(summary: full, profileWeightKg: 84.0)))
print("display-cold=" + describe(WeightSeries.displayWeight(summary: sparse, profileWeightKg: 84.0)))
print("display-none=" + describe(WeightSeries.displayWeight(summary: nil, profileWeightKg: 84.0)))

// date(forDay:) — noon-anchored, so a day key never rolls to a neighbour.
if let noon = WeightSeries.date(forDay: "2026-12-11", in: zone) {
    print("day-anchor=\(epoch(noon))")
}
print("day-bad=\(WeightSeries.date(forDay: "2026-13-40", in: zone).map(epoch) ?? "nil")")
