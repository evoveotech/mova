import XCTest
import Foundation
@testable import StrandAnalytics
import WhoopStore

/// Mirror of `FastingSwiftOracleTest` (Android): pins `FastingTimer` against the same canonical
/// `Tools/FastingOracle` output. The expected block is the verbatim stdout of
/// `cd Tools/FastingOracle && swift run` — regenerate from the tool, never hand-edit.
/// Spec 033 AC-01: this direction stops the Swift side drifting after the oracle is written.
/// The second half exercises the store-coupled ops (spec 033 FR-03) against an in-memory
/// `WhoopStore` — the Kotlin mirror lives in `FoodStoreTest`'s `fasting*` cases.
final class FastingTimerTests: XCTestCase {

    private let start = 1_766_000_000

    private func fast(id: String, startTs: Int, endTs: Int? = nil, targetMinutes: Int? = nil,
                      mealAt: Int? = nil, endAsked: Bool = false) -> FastingWindow {
        FastingWindow(id: id, deviceId: "mova-fasting", startTs: startTs, endTs: endTs,
                      targetMinutes: targetMinutes, mealAt: mealAt, endAsked: endAsked,
                      createdTs: startTs)
    }

    private func i(_ v: Int?) -> String { v.map { String($0) } ?? "nil" }

    private func describe(_ tag: String, _ f: FastingWindow) -> String {
        "\(tag)=id:\(f.id),deviceId:\(f.deviceId),startTs:\(f.startTs),endTs:\(i(f.endTs))," +
        "targetMinutes:\(i(f.targetMinutes)),mealAt:\(i(f.mealAt)),endAsked:\(f.endAsked)," +
        "createdTs:\(f.createdTs)"
    }

    private func describe(_ tag: String, _ s: FastingTimer.Status) -> String {
        "\(tag)=id:\(s.id),startTs:\(s.startTs),targetMinutes:\(i(s.targetMinutes))," +
        "elapsedSeconds:\(s.elapsedSeconds),targetEndTs:\(i(s.targetEndTs))," +
        "remainingSeconds:\(i(s.remainingSeconds)),targetReached:\(s.targetReached)," +
        "elapsedText:\(s.elapsedText),remainingText:\(s.remainingText ?? "nil")"
    }

    private func describe(_ tag: String, _ l: FastingTimer.Line?) -> String {
        guard let l else { return "\(tag)=nil" }
        return "\(tag)=id:\(l.id),startTs:\(l.startTs),endTs:\(l.endTs),seconds:\(l.seconds)," +
            "durationText:\(l.durationText)"
    }

    private func describe(_ tag: String, _ f: FastingWindow?) -> String {
        f.map { describe(tag, $0) } ?? "\(tag)=nil"
    }

    private func describe(_ tag: String, _ o: FastingTimer.StopOutcome) -> String {
        switch o {
        case .dropped: return "\(tag)=dropped"
        case .none: return "\(tag)=none"
        case .kept(let f): return describe("\(tag)-kept", f)
        }
    }

    private func describe(_ tag: String, _ a: FastingTimer.Answer) -> String {
        describe("\(tag)-updated", a.updated) + "\n" + "\(tag)-stopAt=\(i(a.stopAt))"
    }

    private func actual() -> String {
        var out = ""

        // durationText
        for (seconds, tag) in [(16 * 3600 + 10 * 60 + 59, "16h10m"), (45 * 60, "45m"),
                               (5 * 3600 + 5 * 60, "5h05m"), (-10, "neg")] {
            out += "durationText-\(tag)=\(FastingTimer.durationText(seconds: seconds))\n"
        }

        // status (no length)
        out += describe("status-plain",
                        FastingTimer.status(fast(id: "a", startTs: start),
                                            now: start + 3600)) + "\n"

        // status (16 h length, before / at / past the end)
        let aimed = fast(id: "b", startTs: start, targetMinutes: 16 * 60)
        out += describe("status-early", FastingTimer.status(aimed, now: start + 12 * 3600)) + "\n"
        out += describe("status-exact", FastingTimer.status(aimed, now: start + 16 * 3600)) + "\n"
        out += describe("status-late", FastingTimer.status(aimed, now: start + 17 * 3600)) + "\n"

        // line
        out += describe("line-kept", FastingTimer.line(fast(id: "c", startTs: start,
                        endTs: start + 16 * 3600 + 600))) + "\n"
        out += describe("line-running",
                        FastingTimer.line(fast(id: "d", startTs: start))) + "\n"

        // endedRange
        for days in [0, 1, 2, 7] {
            let r = FastingTimer.endedRange(now: start + 17 * 3600, days: days)
            out += "endedRange-\(days)=from:\(r.from),to:\(r.to)\n"
        }

        // newFast (target normalization)
        out += describe("newFast-960", FastingTimer.newFast(id: "e", deviceId: "mova-fasting",
                        now: start, targetMinutes: 960)) + "\n"
        out += describe("newFast-nil", FastingTimer.newFast(id: "f", deviceId: "mova-fasting",
                        now: start, targetMinutes: nil)) + "\n"
        out += describe("newFast-neg", FastingTimer.newFast(id: "g", deviceId: "mova-fasting",
                        now: start, targetMinutes: -5)) + "\n"

        // stopping (kept / dropped / clamped-before-start)
        out += describe("stopping-slip",
                        FastingTimer.stopping(fast(id: "h", startTs: start), at: start + 30)) + "\n"
        out += describe("stopping-59",
                        FastingTimer.stopping(fast(id: "h", startTs: start), at: start + 59)) + "\n"
        out += describe("stopping-60",
                        FastingTimer.stopping(fast(id: "h", startTs: start), at: start + 60)) + "\n"
        out += describe("stopping-kept",
                        FastingTimer.stopping(fast(id: "h", startTs: start,
                                                   mealAt: start + 100),
                                              at: start + 16 * 3600 + 600)) + "\n"
        out += describe("stopping-before",
                        FastingTimer.stopping(fast(id: "h", startTs: start), at: start - 500)) + "\n"

        // notingMeal
        let running = fast(id: "i", startTs: start)
        out += describe("noteMeal-before", FastingTimer.notingMeal(running,
                        loggedAt: [start - 600], now: start + 3600)) + "\n"
        out += describe("noteMeal-during", FastingTimer.notingMeal(running,
                        loggedAt: [start + 14 * 3600 + 60, start + 14 * 3600],
                        now: start + 14 * 3600 + 120)) + "\n"
        out += describe("noteMeal-future-clamp", FastingTimer.notingMeal(running,
                        loggedAt: [start + 400], now: start + 360)) + "\n"
        out += describe("noteMeal-beyond-slack", FastingTimer.notingMeal(running,
                        loggedAt: [start + 800], now: start + 360)) + "\n"
        out += describe("noteMeal-asked", FastingTimer.notingMeal(
                        fast(id: "i", startTs: start, endAsked: true),
                        loggedAt: [start + 600], now: start + 700)) + "\n"
        out += describe("noteMeal-noted", FastingTimer.notingMeal(
                        fast(id: "i", startTs: start, mealAt: start + 100),
                        loggedAt: [start + 600], now: start + 700)) + "\n"

        // asksToEnd
        let askRunningNil = FastingTimer.asksToEnd(fast(id: "j", startTs: start))
        let askPending = FastingTimer.asksToEnd(fast(id: "j", startTs: start,
                                                     mealAt: start + 100))
        let askAsked = FastingTimer.asksToEnd(fast(id: "j", startTs: start,
                                                   mealAt: start + 100, endAsked: true))
        let askEnded = FastingTimer.asksToEnd(fast(id: "j", startTs: start,
                                                   endTs: start + 600, mealAt: start + 100))
        out += "asksToEnd-running-nil=\(askRunningNil)\n"
        out += "asksToEnd-pending=\(askPending)\n"
        out += "asksToEnd-asked=\(askAsked)\n"
        out += "asksToEnd-ended=\(askEnded)\n"

        // answering
        out += describe("answer-keep", FastingTimer.answering(
            fast(id: "k", startTs: start, mealAt: start + 14 * 3600),
            endFast: false, now: start + 15 * 3600)) + "\n"
        out += describe("answer-end", FastingTimer.answering(
            fast(id: "k", startTs: start, mealAt: start + 14 * 3600),
            endFast: true, now: start + 15 * 3600)) + "\n"
        out += describe("answer-end-nomeal", FastingTimer.answering(
            fast(id: "k", startTs: start), endFast: true, now: start + 15 * 3600)) + "\n"

        return out
    }

    // === Tools/FastingOracle stdout (verbatim — regenerate, never hand-edit) ===
    private let expected = """
durationText-16h10m=16 h 10
durationText-45m=0 h 45
durationText-5h05m=5 h 05
durationText-neg=0 h 00
status-plain=id:a,startTs:1766000000,targetMinutes:nil,elapsedSeconds:3600,targetEndTs:nil,remainingSeconds:nil,targetReached:false,elapsedText:1 h 00,remainingText:nil
status-early=id:b,startTs:1766000000,targetMinutes:960,elapsedSeconds:43200,targetEndTs:1766057600,remainingSeconds:14400,targetReached:false,elapsedText:12 h 00,remainingText:4 h 00
status-exact=id:b,startTs:1766000000,targetMinutes:960,elapsedSeconds:57600,targetEndTs:1766057600,remainingSeconds:0,targetReached:true,elapsedText:16 h 00,remainingText:nil
status-late=id:b,startTs:1766000000,targetMinutes:960,elapsedSeconds:61200,targetEndTs:1766057600,remainingSeconds:0,targetReached:true,elapsedText:17 h 00,remainingText:nil
line-kept=id:c,startTs:1766000000,endTs:1766058200,seconds:58200,durationText:16 h 10
line-running=nil
endedRange-0=from:1765974800,to:1766061200
endedRange-1=from:1765974800,to:1766061200
endedRange-2=from:1765888400,to:1766061200
endedRange-7=from:1765456400,to:1766061200
newFast-960=id:e,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:960,mealAt:nil,endAsked:false,createdTs:1766000000
newFast-nil=id:f,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
newFast-neg=id:g,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
stopping-slip=dropped
stopping-59=dropped
stopping-60-kept=id:h,deviceId:mova-fasting,startTs:1766000000,endTs:1766000060,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
stopping-kept-kept=id:h,deviceId:mova-fasting,startTs:1766000000,endTs:1766058200,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
stopping-before=dropped
noteMeal-before=nil
noteMeal-during=id:i,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:1766050400,endAsked:false,createdTs:1766000000
noteMeal-future-clamp=id:i,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:1766000360,endAsked:false,createdTs:1766000000
noteMeal-beyond-slack=nil
noteMeal-asked=nil
noteMeal-noted=nil
asksToEnd-running-nil=false
asksToEnd-pending=true
asksToEnd-asked=false
asksToEnd-ended=false
answer-keep-updated=id:k,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:true,createdTs:1766000000
answer-keep-stopAt=nil
answer-end-updated=id:k,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:true,createdTs:1766000000
answer-end-stopAt=1766050400
answer-end-nomeal-updated=id:k,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:true,createdTs:1766000000
answer-end-nomeal-stopAt=1766054000
"""
        + "\n"

    func testFastingTimerMatchesTheOracle() {
        XCTAssertEqual(actual(), expected)
    }

    // MARK: - Store-coupled ops (spec 033 FR-03; Kotlin mirror: FoodStoreTest.fasting*)

    func testOneClockAtATime() async throws {
        let store = try await WhoopStore.inMemory()
        let first = try await FastingTimer.start(store: store, now: start, targetMinutes: 960)
        let again = try await FastingTimer.start(store: store, now: start + 100,
                                                 targetMinutes: nil)
        XCTAssertEqual(first, again)
        let changed = try await FastingTimer.setTarget(store: store, minutes: 18 * 60)
        XCTAssertEqual(changed?.targetMinutes, 1080)
        let last = await FastingTimer.lastTargetMinutes(store: store)
        XCTAssertEqual(last, 1080)
    }

    func testStoppingKeepsTheFastAndASlipIsDropped() async throws {
        let store = try await WhoopStore.inMemory()
        try await FastingTimer.start(store: store, now: start, targetMinutes: nil)
        let slip = try await FastingTimer.stop(store: store, at: start + 30)
        XCTAssertEqual(slip, .dropped)
        let running = try await store.runningFast()
        let latest = try await store.latestFast()
        XCTAssertNil(running)
        XCTAssertNil(latest)
        let nothing = try await FastingTimer.stop(store: store, at: start + 60)
        XCTAssertEqual(nothing, .none)

        try await FastingTimer.start(store: store, now: start, targetMinutes: 960)
        guard case .kept(let kept) = try await FastingTimer.stop(store: store,
                                                                 at: start + 16 * 3600 + 600) else {
            return XCTFail("kept")
        }
        XCTAssertEqual(FastingTimer.line(kept)?.durationText, "16 h 10")
        let ended = await FastingTimer.ended(store: store, now: start + 17 * 3600, days: 2)
        XCTAssertEqual(ended.map(\.id), [kept.id])
        let deleted = await FastingTimer.delete(store: store, id: kept.id)
        XCTAssertTrue(deleted)
        let after = await FastingTimer.ended(store: store, now: start + 17 * 3600, days: 2)
        XCTAssertTrue(after.isEmpty)
    }

    func testAMealDuringAFastAsksOnceAndEndsItWhenEaten() async throws {
        let store = try await WhoopStore.inMemory()
        try await FastingTimer.start(store: store, now: start, targetMinutes: nil)
        // A meal from before the fast asks nothing.
        await FastingTimer.noteMeal(store: store, loggedAt: [start - 600], now: start + 3600)
        let before = await FastingTimer.pendingQuestion(store: store)
        XCTAssertNil(before)
        // A meal during it asks; ending ends at the meal, not at the answer.
        await FastingTimer.noteMeal(store: store,
                                    loggedAt: [start + 14 * 3600, start + 14 * 3600 + 60],
                                    now: start + 14 * 3600 + 120)
        let pending = await FastingTimer.pendingQuestion(store: store)
        XCTAssertEqual(pending?.mealAt, start + 14 * 3600)
        guard case .kept(let ended) = try await FastingTimer.answer(store: store, endFast: true,
                                                                    now: start + 15 * 3600) else {
            return XCTFail("ended")
        }
        XCTAssertEqual(ended.endTs, start + 14 * 3600)
        let after = await FastingTimer.pendingQuestion(store: store)
        XCTAssertNil(after)
    }

    func testKeepingTheFastIsNotAskedAgain() async throws {
        let store = try await WhoopStore.inMemory()
        try await FastingTimer.start(store: store, now: start, targetMinutes: nil)
        await FastingTimer.noteMeal(store: store, loggedAt: [start + 3600], now: start + 3600)
        guard case .kept(let kept) = try await FastingTimer.answer(store: store, endFast: false,
                                                                   now: start + 3700) else {
            return XCTFail("kept")
        }
        XCTAssertNil(kept.endTs)
        XCTAssertTrue(kept.endAsked)
        await FastingTimer.noteMeal(store: store, loggedAt: [start + 7200], now: start + 7200)
        let pending = await FastingTimer.pendingQuestion(store: store)
        XCTAssertNil(pending)
        let running = try await store.runningFast()
        XCTAssertNotNil(running)
    }

    /// The wearer's own windows and a foreign device's never mix: `runningFast`/`endedFasts`/
    /// `latestFast` are device-scoped (MOVA's v54 schema carries `deviceId`; the fork's did not).
    func testFastsAreDeviceScoped() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveFastingWindow(
            FastingWindow(id: "other", deviceId: "apple-health", startTs: start,
                          createdTs: start))
        try await store.saveFastingWindow(
            FastingWindow(id: "other2", deviceId: "apple-health", startTs: start + 10,
                          createdTs: start + 10))
        // The wearer sees no fast: both rows are foreign.
        let running = try await store.runningFast()
        let latest = try await store.latestFast()
        XCTAssertNil(running)
        XCTAssertNil(latest)
        // Deletes are not device-scoped (ids are unique).
        let removed = try await store.deleteFastingWindow(id: "other")
        let removedTwice = try await store.deleteFastingWindow(id: "other")
        XCTAssertTrue(removed)
        XCTAssertFalse(removedTwice)
    }
}
