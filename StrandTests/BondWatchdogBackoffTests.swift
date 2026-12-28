import XCTest
@testable import Strand

/// Pins the #971 bond-handshake watchdog pacer — the port of Android's `BondWatchdogBackoffTest`. A
/// slow-but-healthy bond must get progressively MORE time before the #50 watchdog bounces it, and a
/// handshake that never completes must STOP bouncing after a capped number of tries (surfacing the
/// re-pair guide + pausing auto-reconnect) instead of looping forever. Pure value type → no
/// CoreBluetooth seam needed, same shape as `PostBondTimeoutLoopDetectorTests`.
final class BondWatchdogBackoffTests: XCTestCase {

    // The first (0-bounce) window is exactly the historical fixed 7s, so the common first connect is
    // unchanged. Each subsequent bounce widens the window by the step, capped at the ceiling.
    func testWindowEscalatesPerBounceAndCaps() {
        let b = BondWatchdogBackoff(baseWindowMs: 7_000, stepMs: 3_000, maxWindowMs: 16_000)
        XCTAssertEqual(b.windowMsForAttempt(0), 7_000,
                       "0 bounces → historical 7s (unchanged first connect)")
        XCTAssertEqual(b.windowMsForAttempt(1), 10_000)
        XCTAssertEqual(b.windowMsForAttempt(2), 13_000)
        XCTAssertEqual(b.windowMsForAttempt(3), 16_000)
        // Past the cap the window holds at the ceiling — a dead handshake can't wait minutes.
        XCTAssertEqual(b.windowMsForAttempt(4), 16_000, "capped at the ceiling")
        XCTAssertEqual(b.windowMsForAttempt(99), 16_000)
    }

    // A negative / uninitialised prior-bounce count coerces to the base window, never a sub-base value.
    func testNegativePriorBouncesCoerceToBase() {
        let b = BondWatchdogBackoff(baseWindowMs: 7_000, stepMs: 3_000, maxWindowMs: 16_000)
        XCTAssertEqual(b.windowMsForAttempt(-5), 7_000)
    }

    // currentWindowMs() reflects the bounces recorded so far: it widens after each bounce, so the NEXT
    // armed watchdog is the wider window.
    func testCurrentWindowTracksRecordedBounces() {
        var b = BondWatchdogBackoff(baseWindowMs: 7_000, stepMs: 3_000, maxWindowMs: 16_000, giveUpThreshold: 4)
        XCTAssertEqual(b.currentWindowMs(), 7_000)     // no bounces yet
        _ = b.recordBounce(attributable: true)
        XCTAssertEqual(b.currentWindowMs(), 10_000)    // one bounce → next window is wider
        _ = b.recordBounce(attributable: true)
        XCTAssertEqual(b.currentWindowMs(), 13_000)
    }

    // We do NOT give up on the first few bounces — a slow bond just needs a wider window. Give-up fires
    // exactly once, on the bounce that crosses the threshold.
    func testGivesUpOnceAtThreshold() {
        var b = BondWatchdogBackoff(giveUpThreshold: 4)
        XCTAssertFalse(b.recordBounce(attributable: true), "bounce 1 keeps bouncing")
        XCTAssertFalse(b.shouldGiveUp())
        XCTAssertFalse(b.recordBounce(attributable: true), "bounce 2 keeps bouncing")
        XCTAssertFalse(b.recordBounce(attributable: true), "bounce 3 keeps bouncing")
        XCTAssertTrue(b.recordBounce(attributable: true), "bounce 4 crosses the cap → give up (fresh)")
        XCTAssertTrue(b.shouldGiveUp())
        XCTAssertEqual(b.consecutiveBounces, 4)
        // Already gave up → no second "freshly gave up" signal (the caller surfaces the guide once).
        XCTAssertFalse(b.recordBounce(attributable: true), "no repeat give-up signal once tripped")
        XCTAssertTrue(b.shouldGiveUp())
    }

    // A genuine bond (or user reconnect) clears the streak: the next slow handshake starts at the tight
    // base window and can escalate + give up afresh.
    func testResetClearsStreakAndReArmsBaseWindow() {
        var b = BondWatchdogBackoff(baseWindowMs: 7_000, stepMs: 3_000, maxWindowMs: 16_000, giveUpThreshold: 4)
        for _ in 0..<4 { _ = b.recordBounce(attributable: true) }
        XCTAssertTrue(b.shouldGiveUp())
        XCTAssertEqual(b.currentWindowMs(), 16_000)

        b.reset()
        XCTAssertFalse(b.shouldGiveUp(), "give-up cleared after reset")
        XCTAssertEqual(b.consecutiveBounces, 0)
        XCTAssertEqual(b.currentWindowMs(), 7_000, "window back to the tight base after a genuine bond")

        // And it can escalate + give up again, exactly like the first cycle.
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertEqual(b.currentWindowMs(), 10_000)
    }

    // The default configuration is the shipped one: base 7s, +3s per bounce, 16s ceiling, give up at 4.
    func testDefaultsMatchShippedConfig() {
        var b = BondWatchdogBackoff()
        XCTAssertEqual(b.windowMsForAttempt(0), 7_000)
        XCTAssertEqual(b.windowMsForAttempt(1), 10_000)
        XCTAssertEqual(b.windowMsForAttempt(2), 13_000)
        XCTAssertEqual(b.windowMsForAttempt(3), 16_000)
        XCTAssertEqual(b.windowMsForAttempt(4), 16_000)
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertTrue(b.recordBounce(attributable: true), "default give-up threshold is 4")
    }

    /// The 5h 57m pause, as a unit test.
    ///
    /// Four bounces on links whose service discovery never returned must NOT reach the give-up: nothing
    /// was discovered, no handshake was written, and the strap was never asked anything. The window
    /// still escalates on each, because a slow link genuinely should get longer before the next bounce.
    func testBouncesBeforeDiscoveryReturnsNeverReachTheGiveUp() {
        var b = BondWatchdogBackoff()
        for _ in 0..<10 { XCTAssertFalse(b.recordBounce(attributable: false)) }
        XCTAssertFalse(b.shouldGiveUp())
        XCTAssertEqual(b.attributableBounces, 0)
        XCTAssertEqual(b.consecutiveBounces, 10)
        // The window still escalated, capped, exactly as it would have.
        XCTAssertEqual(b.currentWindowMs(), b.windowMsForAttempt(10))
    }

    /// A link that DID discover still gives up on the fourth, so the #971 behaviour is unchanged.
    func testAttributableBouncesStillGiveUpOnTheFourth() {
        var b = BondWatchdogBackoff()
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertTrue(b.recordBounce(attributable: true))
        XCTAssertTrue(b.shouldGiveUp())
    }

    /// Unattributable bounces in between must not shorten the runway for the real ones.
    func testUnattributableBouncesDoNotCountTowardTheThreshold() {
        var b = BondWatchdogBackoff()
        for _ in 0..<3 { _ = b.recordBounce(attributable: false) }
        XCTAssertFalse(b.recordBounce(attributable: true))
        for _ in 0..<3 { _ = b.recordBounce(attributable: false) }
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertFalse(b.recordBounce(attributable: true))
        XCTAssertFalse(b.shouldGiveUp())
        XCTAssertTrue(b.recordBounce(attributable: true))
    }

    /// reset() clears both counters, or a post-bond link would carry the old attributable streak.
    func testResetClearsTheAttributableStreakToo() {
        var b = BondWatchdogBackoff()
        for _ in 0..<2 { _ = b.recordBounce(attributable: true) }
        _ = b.recordBounce(attributable: false)
        b.reset()
        XCTAssertEqual(b.attributableBounces, 0)
        XCTAssertEqual(b.consecutiveBounces, 0)
        XCTAssertFalse(b.shouldGiveUp())
    }

    /// The give-up line quotes `BondWatchdogBackoff.attributableBounces`, so the two counters must be
    /// separately readable and must not drift apart silently. A mixed run is the realistic shape on a
    /// weak link: several bounces before the command channel exists, then the real handshake attempts.
    func testTheTwoCountersAreReportedSeparately() {
        var b = BondWatchdogBackoff()
        for _ in 0..<8 { _ = b.recordBounce(attributable: false) }
        for _ in 0..<2 { _ = b.recordBounce(attributable: true) }
        XCTAssertEqual(b.consecutiveBounces, 10)
        XCTAssertEqual(b.attributableBounces, 2)
        XCTAssertFalse(b.shouldGiveUp())
    }

    /// The regression the attributability split would otherwise have introduced: excusing these bounces
    /// from the pairing give-up must not hand them an unbounded loop instead.
    func testUnattributableBouncingIsItselfBounded() {
        var b = BondWatchdogBackoff()
        for _ in 0..<3 {
            _ = b.recordBounce(attributable: false)
            XCTAssertFalse(b.shouldStopBouncingWithoutCommandChannel())
        }
        _ = b.recordBounce(attributable: false)
        XCTAssertTrue(b.shouldStopBouncingWithoutCommandChannel())
        // …and it is still NOT the pairing give-up, which is the point of keeping them apart.
        XCTAssertFalse(b.shouldGiveUp())
        XCTAssertEqual(b.attributableBounces, 0)
    }

    /// The two caps are independent: real handshake attempts are not spent by weak-link bounces.
    func testTheTwoCapsDoNotConsumeEachOther() {
        var b = BondWatchdogBackoff()
        for _ in 0..<4 { _ = b.recordBounce(attributable: false) }
        XCTAssertTrue(b.shouldStopBouncingWithoutCommandChannel())
        XCTAssertFalse(b.shouldGiveUp())
        for _ in 0..<3 { XCTAssertFalse(b.recordBounce(attributable: true)) }
        XCTAssertTrue(b.recordBounce(attributable: true))
        XCTAssertTrue(b.shouldGiveUp())
    }

    func testResetClearsTheUnattributableCapToo() {
        var b = BondWatchdogBackoff()
        for _ in 0..<5 { _ = b.recordBounce(attributable: false) }
        XCTAssertTrue(b.shouldStopBouncingWithoutCommandChannel())
        b.reset()
        XCTAssertEqual(b.unattributableBounces, 0)
        XCTAssertFalse(b.shouldStopBouncingWithoutCommandChannel())
    }
}

/// Pins the #982 never-bonded self-drop gate — the port of Android's `NeverBondedSelfDropGiveUpTest`.
/// A strap that connects + subscribes but never bonds and self-drops before the watchdog fires feeds
/// the SAME give-up counter, so the loop is bounded. The gate is deliberately narrow so a HEALTHY
/// connect (didBond == true) and every other disconnect class is not counted.
final class NeverBondedSelfDropTests: XCTestCase {

    /// The #982 case: connected, subscribed, never bonded, involuntary self-drop, first time.
    func testCountsTheNeverBondedSelfDrop() {
        XCTAssertTrue(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: false)
        )
    }

    /// A healthy strap that bonded on the first connect (didBond == true) is NEVER counted — its
    /// behaviour is unchanged, so we don't manufacture a give-up on a normal transient post-bond drop.
    func testBondedDropIsNotCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: true, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: false)
        )
    }

    /// A connect that never reached connected (failedConnect) is a different path — not counted.
    func testFailedConnectIsNotCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: false, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: false)
        )
    }

    /// A user-/app-initiated disconnect must never accrue toward the give-up.
    func testIntentionalDisconnectIsNotCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: true,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: false)
        )
    }

    /// The stale-direct-bond fallback already has its own scan-recovery path (#78); don't double-handle
    /// it. (Unreachable on iOS — the argument is a constant false at the call site — but the parameter
    /// is kept so the twin signatures read the same and cannot silently drift.)
    func testStaleDirectBondIsNotCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: true, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: false)
        )
    }

    /// Our OWN bond-watchdog bounce was ALREADY counted by `onBondWatchdog` — excluding it here is what
    /// stops a single cycle being double-counted. (Kotlin twin: `status != GATT_CONN_TERMINATE_LOCAL_HOST`.)
    func testOwnWatchdogBounceIsNotDoubleCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: true,
                alreadyPausedForBondLoop: false, helloSuppressed: false)
        )
    }

    /// Once we've already paused for the bond loop, stop counting — the guide is up and reconnect is off.
    func testAlreadyPausedIsNotCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: true, helloSuppressed: false)
        )
    }

    /// A deliberately-suppressed strap (#1635) is never counted: suppression makes `didBond`
    /// permanently false BY DESIGN, so an ordinary drop would otherwise look like "connects but never
    /// pairs" and march the counter toward a pause — undoing the suppression and blaming a stale
    /// pairing for a state MOVA chose.
    func testSuppressedStrapIsNotCounted() {
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: true)
        )
    }

    /// Integration: repeated never-bonded self-drops accrue toward the SAME #971 counter and hand off at
    /// the give-up threshold (4) — and NOT before — bounding the loop instead of looping forever.
    func testRepeatedSelfDropsGiveUpAtThreshold() {
        var backoff = BondWatchdogBackoff(giveUpThreshold: 4)
        // Mirror the didDisconnectPeripheral call: only recordBounce when the gate passes.
        func cycle() -> Bool {
            let gate = shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: backoff.shouldGiveUp(), helloSuppressed: false)
            return gate && backoff.recordBounce(attributable: true)
        }
        XCTAssertFalse(cycle(), "cycle 1 keeps trying")
        XCTAssertFalse(cycle(), "cycle 2 keeps trying")
        XCTAssertFalse(cycle(), "cycle 3 keeps trying")
        XCTAssertTrue(cycle(), "cycle 4 crosses the give-up threshold")
        XCTAssertEqual(backoff.consecutiveBounces, 4)
    }

    /// Integration: a mixed streak of our own watchdog bounces (counted by the watchdog, EXCLUDED here)
    /// interleaved with never-bonded self-drops (counted here) still converges to the shared threshold
    /// without either path double-counting the other.
    func testMixedWatchdogAndSelfDropStreakConverges() {
        var backoff = BondWatchdogBackoff(giveUpThreshold: 4)
        // cycle 1: our watchdog fired first → counted by the watchdog, gate excludes it.
        XCTAssertFalse(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: true,
                alreadyPausedForBondLoop: false, helloSuppressed: false),
            "self-drop gate excludes the watchdog's own bounce")
        _ = backoff.recordBounce(attributable: true)   // the watchdog would have counted this cycle itself
        // cycles 2-3: the strap self-drops before the watchdog — the gate counts these.
        for _ in 0..<2 {
            XCTAssertTrue(
                shouldCountNeverBondedSelfDrop(
                    wasConnected: true, didBond: false, intentionalDisconnect: false,
                    staleDirectBond: false, locallyTerminated: false,
                    alreadyPausedForBondLoop: false, helloSuppressed: false))
            XCTAssertFalse(backoff.recordBounce(attributable: true))
        }
        // the 4th total bounce (2 watchdog-style + this self-drop) crosses the shared threshold.
        XCTAssertTrue(
            shouldCountNeverBondedSelfDrop(
                wasConnected: true, didBond: false, intentionalDisconnect: false,
                staleDirectBond: false, locallyTerminated: false,
                alreadyPausedForBondLoop: false, helloSuppressed: false))
        XCTAssertTrue(backoff.recordBounce(attributable: true),
                      "shared streak crosses the give-up threshold at 4")
        XCTAssertEqual(backoff.consecutiveBounces, 4)
    }
}
