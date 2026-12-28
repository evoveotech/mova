import Foundation

/// #971: paces the bonded-handshake watchdog so a genuinely SLOW bond gets progressively more time
/// before the link is bounced, and a strap whose handshake never completes stops bouncing after a
/// capped number of tries instead of looping forever.
///
/// Kotlin twin: `com.mova.ble.BondWatchdogBackoff` — byte-for-byte the same counters, windows and caps.
/// The watchdog itself is the port of Android's `WhoopBleClient.onBondWatchdog` (#50): CoreBluetooth was
/// assumed to own bonding so iOS shipped no handshake stall fuse — but a reconnect whose bond write or
/// CLIENT_HELLO never completes leaves the exact wedge Android bounces out of: the link is up,
/// `state.connected` is true, no handshake runs, and NOTHING ends it (keep-alive starts inside the
/// handshake it gates on), so the app reads "connected" yet never syncs until a manual rescan.
///
/// The failure this fixes is DISTINCT from the #617 `PostBondTimeoutLoopDetector` loop: #617 is a strap
/// that DOES reach a genuine encrypted bond and then drops ~1s later with a connection timeout. #971 is
/// the handshake never LANDING inside the window at all — the bond write / CLIENT_HELLO is slow or goes
/// unanswered, the watchdog fires mid-handshake and bounces the link, the drop reconnects, and the bond
/// phase itself never backs off because STATE_CONNECTED keeps zeroing the reconnect backoff — so
/// bond → window → bounce → reconnect → bond → window → bounce, indefinitely, and the user never sees a
/// re-pair guide.
///
/// The fix has three parts, all decided here so they're unit-testable without a CoreBluetooth seam
/// (same shape as `PostBondTimeoutLoopDetector` / `BondRefusalGiveUp`):
///
///  1. ESCALATE the watchdog window per consecutive bounce (`windowMsForAttempt`) so a slow-but-healthy
///     handshake that just needs 9-10s gets it on the second/third try instead of being bounced forever
///     at a too-tight 7s. Capped so a truly dead handshake can't wait minutes.
///  2. COUNT consecutive bounces (`recordBounce`); the streak survives the intermediate reconnect
///     (unlike the reconnect backoff), and is cleared only by a genuine bond (`reset`) or an explicit
///     user reconnect — exactly like `bondRefusalStreak` / `BondRefusalGiveUp`.
///  3. GIVE UP after `giveUpThreshold` bounces (`shouldGiveUp`): stop bouncing, surface the EXISTING
///     re-pair guide and pause auto-reconnect (reusing the #747/#844 pause machinery), so a strap that
///     genuinely can't finish the handshake stops draining the battery.
struct BondWatchdogBackoff {
    /// The first (tightest) watchdog window, matching the historical fixed 7s #50 timeout.
    let baseWindowMs: Int
    /// Extra time added to the window per prior bounce (attempt 1 → base, 2 → base+step, ...).
    let stepMs: Int
    /// Ceiling — a slow handshake gets at most this long before a bounce, so a dead one can't hang.
    let maxWindowMs: Int
    /// Consecutive bounces before we STOP bouncing and hand off to the re-pair guide + auto-reconnect
    /// pause. 4 (not the #617 detector's 2): each bounce here also costs a full reconnect + rediscover,
    /// so we give a slow-but-recoverable handshake several escalating windows (7s, 10s, 13s, 16s) before
    /// we declare it stuck, which is generous enough that a genuinely healthy slow bond lands first.
    let giveUpThreshold: Int

    /// Consecutive bond-watchdog bounces with no genuine bond in between. Drives the window escalation.
    private(set) var consecutiveBounces = 0

    /// The subset of `consecutiveBounces` that actually says something about BONDING, and the only one
    /// `giveUpThreshold` is measured against.
    ///
    /// A bounce is attributable only when the link reached the phase this watchdog is for. On a marginal
    /// link service discovery has not returned when the window expires: nothing was discovered, no
    /// handshake was written, and the strap was never asked anything. Counting that toward the give-up
    /// is how a range problem came to pause auto-reconnect for hours while reporting "strap keeps
    /// refusing to pair". Escalating the WINDOW on those bounces is still right (a slow link should get
    /// longer), which is why the two counters are separate rather than one gated counter.
    private(set) var attributableBounces = 0

    /// True once `giveUpThreshold` bounces have accrued — the caller must stop bouncing and hand off.
    private(set) var gaveUp = false

    /// Bounces that said nothing about bonding, because the link never reached the command channel.
    var unattributableBounces: Int { consecutiveBounces - attributableBounces }

    init(baseWindowMs: Int = 7_000, stepMs: Int = 3_000, maxWindowMs: Int = 16_000, giveUpThreshold: Int = 4) {
        self.baseWindowMs = baseWindowMs
        self.stepMs = stepMs
        self.maxWindowMs = maxWindowMs
        self.giveUpThreshold = giveUpThreshold
    }

    /// The watchdog window to arm for the NEXT handshake, given the bounces seen so far. Escalates from
    /// `baseWindowMs` by `stepMs` per prior bounce, capped at `maxWindowMs`. With 0 bounces this is the
    /// historical 7s, so the first, common healthy connect is UNCHANGED.
    func currentWindowMs() -> Int { windowMsForAttempt(consecutiveBounces) }

    /// Pure window schedule: `priorBounces` = how many bounces have already happened (0-based).
    func windowMsForAttempt(_ priorBounces: Int) -> Int {
        min(baseWindowMs + stepMs * max(0, priorBounces), maxWindowMs)
    }

    /// Record one bond-watchdog bounce (the handshake didn't land inside its window). Returns true if
    /// THIS bounce freshly crossed `giveUpThreshold` — the caller then stops bouncing and surfaces the
    /// re-pair guide + pauses auto-reconnect exactly once.
    ///
    /// `attributable` is whether this bounce is evidence about BONDING: false when the link never
    /// reached the bond phase at all, which on a weak link is the common case rather than an edge one.
    /// It has NO default on purpose — a default is how a counter comes to count things nobody decided it
    /// should. An unattributable bounce still escalates the window — it is still a link that did not get
    /// where it needed to in time — but it can never trip the give-up, because there is nothing to give
    /// up ON.
    mutating func recordBounce(attributable: Bool) -> Bool {
        consecutiveBounces += 1
        guard attributable else { return false }
        attributableBounces += 1
        if !gaveUp && attributableBounces >= giveUpThreshold {
            gaveUp = true
            return true
        }
        return false
    }

    /// Whether the caller should give up bouncing now (already at/over the threshold).
    func shouldGiveUp() -> Bool { gaveUp }

    /// Should the caller STOP bouncing links that never reached the command channel?
    ///
    /// Bouncing is bounded in both directions or it is not bounded at all. Excusing these bounces from
    /// the give-up (which is right — they are no evidence about pairing) would otherwise hand them an
    /// infinite loop instead: a link that never completes discovery would be dropped every window,
    /// forever, which is precisely the battery drain `giveUpThreshold` was introduced to end.
    ///
    /// The CONSEQUENCE differs, and that is the whole point of keeping them apart. Reaching the pairing
    /// give-up pauses auto-reconnect and tells the user to re-pair. Reaching this one only stops the
    /// bouncing: auto-reconnect keeps running, because a weak link is transient and the next attempt may
    /// well succeed, and the link is left up, because the standard HR profile can still be delivering
    /// the only data a strap that cannot bond will ever give (#1635).
    func shouldStopBouncingWithoutCommandChannel() -> Bool { unattributableBounces >= giveUpThreshold }

    /// Clear the streak: a genuine bond landed, or the user explicitly reconnected. Re-arms the tight
    /// base window and lets a later slow handshake escalate afresh.
    mutating func reset() {
        consecutiveBounces = 0
        attributableBounces = 0
        gaveUp = false
    }
}

/// #982: should this involuntary disconnect feed the #971 bond-watchdog give-up counter? A strap that
/// reaches connected and subscribes but never lands a genuine bond can self-drop BEFORE the escalating
/// bond watchdog fires — so `onBondWatchdog`'s `recordBounce` (which only counts our own teardown) never
/// runs, and the #617 `PostBondTimeoutLoopDetector` skips it (never bonded, and not a connection
/// timeout). Neither give-up counter advances while the reconnect loop runs unbounded and drains the
/// battery. Pulled out as a pure function so the gate is unit-testable without a BLE seam (same shape
/// as `BondWatchdogBackoff`).
///
/// True ONLY for that case: the link was actually held (`wasConnected`) but never bonded (`didBond`
/// false), the drop was involuntary (not `intentionalDisconnect`), it was not the stale-direct-bond
/// scan-fallback (`staleDirectBond`), it was not our OWN watchdog/local teardown (`locallyTerminated` —
/// already counted by `onBondWatchdog`), and we are not already paused. A healthy strap that bonds on
/// the first connect has `didBond == true`, so it is never counted and its behaviour is unchanged.
///
/// `helloSuppressed` excludes the #1635 strap, and it is not optional. Suppression makes `didBond`
/// PERMANENTLY false by design — the handshake is deliberately not being sent — so every ordinary
/// involuntary drop (out of range, radio off, a walk away from the phone) would otherwise look like
/// "connects but never pairs" and march this counter toward a pause. That would undo the suppression a
/// few drops later and hand the user a re-pair guide blaming a stale pairing, for a strap whose
/// unbonded state MOVA chose on purpose. Not-bonding is only evidence of a fault when we were actually
/// trying to bond.
///
/// Kotlin twin: `com.mova.ble.WhoopBleClient.shouldCountNeverBondedSelfDrop`. Two deliberate
/// adaptations: Kotlin's `status != GATT_CONN_TERMINATE_LOCAL_HOST` (HCI 0x16) is `locallyTerminated`
/// here, because CoreBluetooth reports no HCI status on a teardown — the caller passes the marker it
/// set when it dropped the link itself. And `staleDirectBond` has no iOS analogue — Android's
/// bonded-fast-path scan fallback exists because its reconnect modes differ; on iOS the targeted
/// connect IS the reconnect mechanism, so the caller passes `false`. Both names are kept so the two
/// signatures read the same and cannot silently drift.
func shouldCountNeverBondedSelfDrop(
    wasConnected: Bool,
    didBond: Bool,
    intentionalDisconnect: Bool,
    staleDirectBond: Bool,
    locallyTerminated: Bool,
    alreadyPausedForBondLoop: Bool,
    helloSuppressed: Bool
) -> Bool {
    wasConnected && !didBond && !intentionalDisconnect && !staleDirectBond &&
        !locallyTerminated && !alreadyPausedForBondLoop && !helloSuppressed
}
