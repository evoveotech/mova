import Foundation
import StrandAnalytics
import WhoopStore

// Oracle for specs/033 AC-01: runs the fasting-timer pure twins over a fixed
// fixture spread and prints a canonical line per case. Its stdout is pasted
// verbatim into android/.../FastingSwiftOracleTest.kt — regenerate with
// `swift run`, never edit the Kotlin literal to make it pass.
//
// Every input is an epoch integer — no dates, no zones — so the output is
// machine-independent.

let start = 1_766_000_000

func fast(id: String, startTs: Int, endTs: Int? = nil, targetMinutes: Int? = nil,
          mealAt: Int? = nil, endAsked: Bool = false) -> FastingWindow {
    FastingWindow(id: id, deviceId: "mova-fasting", startTs: startTs, endTs: endTs,
                  targetMinutes: targetMinutes, mealAt: mealAt, endAsked: endAsked,
                  createdTs: startTs)
}

func i(_ v: Int?) -> String { v.map { String($0) } ?? "nil" }

func emit(_ tag: String, _ f: FastingWindow) {
    print("\(tag)=id:\(f.id),deviceId:\(f.deviceId),startTs:\(f.startTs),endTs:\(i(f.endTs))," +
          "targetMinutes:\(i(f.targetMinutes)),mealAt:\(i(f.mealAt)),endAsked:\(f.endAsked)," +
          "createdTs:\(f.createdTs)")
}

func emit(_ tag: String, _ s: FastingTimer.Status) {
    print("\(tag)=id:\(s.id),startTs:\(s.startTs),targetMinutes:\(i(s.targetMinutes))," +
          "elapsedSeconds:\(s.elapsedSeconds),targetEndTs:\(i(s.targetEndTs))," +
          "remainingSeconds:\(i(s.remainingSeconds)),targetReached:\(s.targetReached)," +
          "elapsedText:\(s.elapsedText),remainingText:\(s.remainingText ?? "nil")")
}

func emit(_ tag: String, _ l: FastingTimer.Line?) {
    guard let l else { print("\(tag)=nil"); return }
    print("\(tag)=id:\(l.id),startTs:\(l.startTs),endTs:\(l.endTs),seconds:\(l.seconds)," +
          "durationText:\(l.durationText)")
}

func emit(_ tag: String, _ f: FastingWindow?) {
    guard let f else { print("\(tag)=nil"); return }
    emit(tag, f)
}

func emit(_ tag: String, _ o: FastingTimer.StopOutcome) {
    switch o {
    case .dropped: print("\(tag)=dropped")
    case .none: print("\(tag)=none")
    case .kept(let f): emit("\(tag)-kept", f)
    }
}

func emit(_ tag: String, _ a: FastingTimer.Answer) {
    emit("\(tag)-updated", a.updated)
    print("\(tag)-stopAt=\(i(a.stopAt))")
}

// MARK: - durationText

for (seconds, tag) in [(16 * 3600 + 10 * 60 + 59, "16h10m"), (45 * 60, "45m"),
                       (5 * 3600 + 5 * 60, "5h05m"), (-10, "neg")] {
    print("durationText-\(tag)=\(FastingTimer.durationText(seconds: seconds))")
}

// MARK: - status (no length)

emit("status-plain", FastingTimer.status(fast(id: "a", startTs: start), now: start + 3600))

// MARK: - status (16 h length, before / at / past the end)

let aimed = fast(id: "b", startTs: start, targetMinutes: 16 * 60)
emit("status-early", FastingTimer.status(aimed, now: start + 12 * 3600))
emit("status-exact", FastingTimer.status(aimed, now: start + 16 * 3600))
emit("status-late", FastingTimer.status(aimed, now: start + 17 * 3600))

// MARK: - line

emit("line-kept", FastingTimer.line(fast(id: "c", startTs: start,
                                         endTs: start + 16 * 3600 + 600)))
emit("line-running", FastingTimer.line(fast(id: "d", startTs: start)))

// MARK: - endedRange

for days in [0, 1, 2, 7] {
    let r = FastingTimer.endedRange(now: start + 17 * 3600, days: days)
    print("endedRange-\(days)=from:\(r.from),to:\(r.to)")
}

// MARK: - newFast (target normalization)

emit("newFast-960", FastingTimer.newFast(id: "e", deviceId: "mova-fasting", now: start,
                                         targetMinutes: 960))
emit("newFast-nil", FastingTimer.newFast(id: "f", deviceId: "mova-fasting", now: start,
                                         targetMinutes: nil))
emit("newFast-neg", FastingTimer.newFast(id: "g", deviceId: "mova-fasting", now: start,
                                         targetMinutes: -5))

// MARK: - stopping (kept / dropped / clamped-before-start)

emit("stopping-slip", FastingTimer.stopping(fast(id: "h", startTs: start), at: start + 30))
emit("stopping-59", FastingTimer.stopping(fast(id: "h", startTs: start), at: start + 59))
emit("stopping-60", FastingTimer.stopping(fast(id: "h", startTs: start), at: start + 60))
emit("stopping-kept", FastingTimer.stopping(fast(id: "h", startTs: start, mealAt: start + 100),
                                            at: start + 16 * 3600 + 600))
emit("stopping-before", FastingTimer.stopping(fast(id: "h", startTs: start), at: start - 500))

// MARK: - notingMeal

let running = fast(id: "i", startTs: start)
emit("noteMeal-before", FastingTimer.notingMeal(running, loggedAt: [start - 600],
                                                now: start + 3600))
emit("noteMeal-during", FastingTimer.notingMeal(running, loggedAt: [start + 14 * 3600 + 60,
                                                                  start + 14 * 3600],
                                                now: start + 14 * 3600 + 120))
emit("noteMeal-future-clamp", FastingTimer.notingMeal(running, loggedAt: [start + 400],
                                                      now: start + 360))
emit("noteMeal-beyond-slack", FastingTimer.notingMeal(running, loggedAt: [start + 800],
                                                      now: start + 360))
emit("noteMeal-asked", FastingTimer.notingMeal(fast(id: "i", startTs: start, endAsked: true),
                                               loggedAt: [start + 600], now: start + 700))
emit("noteMeal-noted", FastingTimer.notingMeal(fast(id: "i", startTs: start,
                                                    mealAt: start + 100),
                                               loggedAt: [start + 600], now: start + 700))

// MARK: - asksToEnd

let askRunningNil = FastingTimer.asksToEnd(fast(id: "j", startTs: start))
let askPending = FastingTimer.asksToEnd(fast(id: "j", startTs: start, mealAt: start + 100))
let askAsked = FastingTimer.asksToEnd(fast(id: "j", startTs: start, mealAt: start + 100,
                                         endAsked: true))
let askEnded = FastingTimer.asksToEnd(fast(id: "j", startTs: start, endTs: start + 600,
                                           mealAt: start + 100))
print("asksToEnd-running-nil=\(askRunningNil)")
print("asksToEnd-pending=\(askPending)")
print("asksToEnd-asked=\(askAsked)")
print("asksToEnd-ended=\(askEnded)")

// MARK: - answering

emit("answer-keep", FastingTimer.answering(fast(id: "k", startTs: start, mealAt: start + 14 * 3600),
                                           endFast: false, now: start + 15 * 3600))
emit("answer-end", FastingTimer.answering(fast(id: "k", startTs: start, mealAt: start + 14 * 3600),
                                          endFast: true, now: start + 15 * 3600))
emit("answer-end-nomeal", FastingTimer.answering(fast(id: "k", startTs: start),
                                               endFast: true, now: start + 15 * 3600))
