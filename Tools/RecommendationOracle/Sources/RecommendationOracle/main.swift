import Foundation
import StrandAnalytics
import WhoopStore

// Oracle for specs/029 AC-02: runs the DailyRecommendations evaluator over a
// fixed case spread and prints a canonical line per case. This file is
// compiled together with the StrandAnalytics sources; its stdout is pasted
// verbatim into android/.../DailyRecommendationsSwiftOracleTest.kt.

typealias Night = DailyRecommendations.Night

let zone = TimeZone(secondsFromGMT: 0)!
let day = "2026-12-11"
// Kotlin fixture: now = Instant.parse("2026-12-11T12:00:00Z").
var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
let now = Int(cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!.timeIntervalSince1970)

func dayMinus(_ d: String, _ n: Int) -> String {
    var c = Calendar(identifier: .gregorian); c.timeZone = zone
    var dc = DateComponents(); dc.year = Int(d.prefix(4)); dc.month = Int(d.dropFirst(5).prefix(2)); dc.day = Int(d.suffix(2))
    let date = c.date(from: dc)!.addingTimeInterval(TimeInterval(-n * 86_400))
    let p = c.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
}

func copy(_ n: Night, source: String? = nil, wakeDay: String? = nil, start: Int? = nil, end: Int? = nil,
          asleep: Double?? = nil, need: Double?? = nil, hrv: Double?? = nil, rhr: Int?? = nil) -> Night {
    Night(sourceId: source ?? n.sourceId, wakeDay: wakeDay ?? n.wakeDay,
          startedAt: start ?? n.startedAt, endedAt: end ?? n.endedAt,
          asleepMinutes: asleep ?? n.asleepMinutes, needMinutes: need ?? n.needMinutes,
          hrv: hrv ?? n.hrv, restingHr: rhr ?? n.restingHr)
}

let night = Night(sourceId: "whoop", wakeDay: day, startedAt: now - 43_200, endedAt: now - 14_400,
                  asleepMinutes: 400, needMinutes: 480, hrv: 32, restingHr: 72)
let baseline: [Night] = (1...14).map { o in
    copy(night, wakeDay: dayMinus(day, o), start: night.startedAt - o * 86_400,
         end: night.endedAt - o * 86_400, hrv: 60 + Double(o % 3), rhr: 50 + o % 3)
}

func describe(_ r: DailyRecommendations.Result) -> String {
    switch r {
    case .insufficient: return "insufficient"
    case .noMatch: return "noMatch"
    case .sleepOpportunity(let n): return "sleepOpportunity(\(n.wakeDay))"
    case .activityCheckIn(let n, let s, let e, let hrv, let rhr):
        func pair(_ ev: ReadinessEngine.Evidence) -> String {
            guard case .metric(let v, let b, _, _) = ev else { return "nil" }
            return String(format: "%.4f:%.4f", v, b)
        }
        return "activityCheckIn(\(n.wakeDay),\(s),\(e),hrv=\(pair(hrv)),rhr=\(pair(rhr)))"
    }
}

func show(_ name: String, _ rows: [Night]) {
    print("\(name)=\(describe(DailyRecommendations.evaluate(asOf: now, zone: zone, guidanceDay: day, observations: rows)))")
}

show("sleepWins", baseline + [night])
show("sleepWinsReversed", (baseline + [night]).reversed() + [night])
show("activity", baseline + [copy(night, asleep: 480)])
show("activityOtherSource", baseline.map { copy($0, source: "other") } + [copy(night, asleep: 480)])
show("empty", [])
show("noCurrent", baseline)
show("future", [copy(night, end: now + 1)])
show("conflicting", [night, copy(night, need: 420)])
show("missingNeed", [copy(night, need: .some(nil))])
show("equalSleepHighHrv", baseline + [copy(night, asleep: 479.8, hrv: 100)])
show("impossible", baseline + [copy(night, asleep: 500, need: 540, hrv: 0.1, rhr: 900)])
