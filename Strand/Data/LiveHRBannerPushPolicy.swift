import Foundation

/// When MOVA's Live HR banner (the Lock Screen / Dynamic Island Live Activity) is worth a push.
///
/// WHY THIS EXISTS. The banner is driven off the live heart-rate stream, which ticks about once a second for as
/// long as a strap stays connected, and it used to be pushed on the first tick more than 2 s after the last
/// push — every ~3 s, 1,200 times an hour — whether or not anything on it had changed. Each push wakes the
/// widget extension to re-render the Lock Screen and the Dynamic Island (~3 cpu-s on a throttled 16 Pro Max;
/// the Phase-3 trace showed the extension burning 25.6 cpu-s/120 s, the app's second-biggest cost), and
/// ActivityKit budgets how often an app may update an activity. The banner shows three numbers — the smoothed
/// heart rate, recovery and effort — and the smoothed heart rate is a 10-second median that holds still across
/// most ticks, so most of those pushes re-drew exactly what was already on screen.
///
/// So the banner is pushed when what it shows has changed, and an unchanged banner is re-pushed only often
/// enough to keep its stale date ahead of it. What the banner shows, and how soon a new number reaches it, is
/// unchanged. This is the rule Android's connection notification has followed since #216: re-post only when a
/// rendered field changes.
///
/// The remaining spend is the heart rate itself: during activity the median moves nearly every tick, which let
/// pushes hit `minimumSpacing` — up to ~90 cpu-s/min of widget-extension re-renders. But a one-bpm wiggle
/// re-draws a number the wearer cannot tell apart from the last one, so the heart rate is held to two bars:
/// the move must be at least `significantBpmDelta` (measured against the last PUSHED number, so a slow drift
/// still accumulates into a push), and bpm pushes come no more often than `bpmSpacing`. A smaller move is
/// treated as unchanged — it rides the `staleAfter / 2` refresh and the number is never more than that stale.
///
/// Pure and platform-free so `StrandTests` covers it: `StrandTests` runs on macOS and cannot exercise
/// ActivityKit, so the rule has to live outside the controller to be unit tested at all. (The controller
/// itself IS compiled in CI, by `app-build.yml`'s `MOVAiOS` leg.)
enum LiveHRBannerPushPolicy {

    /// The shortest time between two pushes, as before: well under ActivityKit's update budget.
    static let minimumSpacing: TimeInterval = 2

    /// The shortest time between two pushes where only the heart rate moved: the lock-screen cadence a glance
    /// can appreciate. Costs at most 6 extension renders a minute under a heart rate that never settles.
    static let bpmSpacing: TimeInterval = 10

    /// The smallest heart-rate move worth a push: a one-bpm wiggle re-draws a number indistinguishable from
    /// the last, while a drift the wearer can feel is several bpm.
    static let significantBpmDelta = 2

    /// `shown` is what the banner was last pushed with (nil when this controller has pushed nothing yet, so the
    /// first update always goes out), `next` what it would show now, and `reading` its heart rate. `sinceLastPush`
    /// is how long ago the last push was; `staleAfter` is the stale date each push carries. An unchanged banner is
    /// re-pushed once half of that has passed, so it never reaches its stale date while the strap is connected.
    ///
    /// `reading` is a WRITABLE key path so a bpm-only move can be told from a change to any other field: mask
    /// `next`'s reading back to `shown`'s and an equal result means only the heart rate differs.
    ///
    /// The number giving way to the dash, or coming back, is pushed at once, whatever the spacing. It is often the
    /// last thing that happens: a strap taken off the wrist sends WRIST_OFF and then nothing, so no later tick
    /// retries a push skipped for spacing, and a tester's banner kept "91" for minutes after the strap came off
    /// (24 Sep 2026) until iOS's stale date drew the dash.
    static func due<Content: Equatable>(shown: Content?, next: Content, reading: WritableKeyPath<Content, Int?>,
                                        sinceLastPush: TimeInterval, staleAfter: TimeInterval) -> Bool {
        if let shown, (shown[keyPath: reading] == nil) != (next[keyPath: reading] == nil) { return true }
        guard sinceLastPush > minimumSpacing else { return false }
        guard let shown else { return true }
        var otherFields = next
        otherFields[keyPath: reading] = shown[keyPath: reading]
        if otherFields == shown {
            // Nothing moved but the reading — or nothing moved at all.
            guard let from = shown[keyPath: reading], let to = next[keyPath: reading],
                  abs(to - from) >= significantBpmDelta else {
                return sinceLastPush >= staleAfter / 2
            }
            return sinceLastPush >= bpmSpacing
        }
        return true
    }
}
