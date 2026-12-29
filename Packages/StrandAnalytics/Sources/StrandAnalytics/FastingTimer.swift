import Foundation
import WhoopStore

/// The fasting timer's pure rules — where a fast stands, how it ends, and what a meal during it
/// means. Database-free: every function takes its inputs, so the whole state machine is
/// oracle-testable; the store layer (`WhoopStore`/`FoodStore` twins) applies what these return.
///
/// Kotlin twin: `com.mova.analytics.FastingTimer` (operates on its `Fast` mirror — Kotlin
/// analytics cannot see Room entities). Fork source: `Fasting/FastingTimer.swift` (StrandCore),
/// store calls replaced by returned mutations.
public enum FastingTimer {

    /// The lengths offered, in hours. Plain choices: none is recommended over another.
    /// Kotlin twin: `FastingTimer.TARGET_HOURS`.
    public static let targetHours: [Int] = [12, 14, 16, 18, 20, 24]

    /// A fast stopped within this many seconds of its start was a slip of the finger and is not
    /// kept. Kotlin twin: `FastingTimer.MINIMUM_SECONDS`.
    public static let minimumSeconds = 60

    /// A meal logged up to this long after "now" still counts as eaten now (a clock a little
    /// ahead on the entry). Kotlin twin: `FastingTimer.MEAL_SLACK_SECONDS`.
    public static let mealSlackSeconds = 300

    // MARK: - Reading a running fast

    /// Where a running fast stands at `now`. Kotlin twin: `FastingTimer.Status`.
    public struct Status: Equatable, Codable, Sendable {
        public let id: String
        public let startTs: Int
        public let targetMinutes: Int?
        public let elapsedSeconds: Int
        /// The moment the chosen length is reached; nil without a length.
        public let targetEndTs: Int?
        /// Time left to the chosen length, 0 once reached; nil without a length.
        public let remainingSeconds: Int?
        public let targetReached: Bool
        /// "16 h 05", for the elapsed time.
        public let elapsedText: String
        /// "3 h 55" left, nil without a length or once reached.
        public let remainingText: String?

        public init(id: String, startTs: Int, targetMinutes: Int?, elapsedSeconds: Int,
                    targetEndTs: Int?, remainingSeconds: Int?, targetReached: Bool,
                    elapsedText: String, remainingText: String?) {
            self.id = id
            self.startTs = startTs
            self.targetMinutes = targetMinutes
            self.elapsedSeconds = elapsedSeconds
            self.targetEndTs = targetEndTs
            self.remainingSeconds = remainingSeconds
            self.targetReached = targetReached
            self.elapsedText = elapsedText
            self.remainingText = remainingText
        }
    }

    /// Where `fast` stands at `now`. Kotlin twin: `FastingTimer.status`.
    public static func status(_ fast: FastingWindow, now: Int) -> Status {
        let elapsed = max(0, now - fast.startTs)
        let targetEnd = fast.targetMinutes.map { fast.startTs + $0 * 60 }
        let remaining = targetEnd.map { max(0, $0 - now) }
        let reached = remaining == 0
        return Status(id: fast.id, startTs: fast.startTs, targetMinutes: fast.targetMinutes,
                      elapsedSeconds: elapsed, targetEndTs: targetEnd, remainingSeconds: remaining,
                      targetReached: reached, elapsedText: durationText(seconds: elapsed),
                      remainingText: remaining.flatMap { $0 > 0 ? durationText(seconds: $0) : nil })
    }

    /// A length as hours and two-digit minutes, "16 h 05". The same figure on both phones.
    /// Kotlin twin: `FastingTimer.durationText`.
    public static func durationText(seconds: Int) -> String {
        let total = max(0, seconds) / 60
        return "\(total / 60) h " + String(format: "%02d", total % 60)
    }

    // MARK: - Ended fasts

    /// One ended fast as the day's timeline shows it: "Fasted 16 h 10", at the moment it ended.
    /// Kotlin twin: `FastingTimer.Line`.
    public struct Line: Equatable, Codable, Sendable, Identifiable {
        public let id: String
        public let startTs: Int
        public let endTs: Int
        public let seconds: Int
        /// "16 h 10".
        public let durationText: String

        public init(id: String, startTs: Int, endTs: Int, seconds: Int, durationText: String) {
            self.id = id
            self.startTs = startTs
            self.endTs = endTs
            self.seconds = seconds
            self.durationText = durationText
        }
    }

    /// The timeline line for `fast`; nil while it runs. Kotlin twin: `FastingTimer.line`.
    public static func line(_ fast: FastingWindow) -> Line? {
        guard let end = fast.endTs else { return nil }
        let seconds = max(0, end - fast.startTs)
        return Line(id: fast.id, startTs: fast.startTs, endTs: end, seconds: seconds,
                    durationText: durationText(seconds: seconds))
    }

    /// The window of ended fasts the page reads: `days` days up to `now`.
    /// Kotlin twin: `FastingTimer.endedRange`.
    public static func endedRange(now: Int, days: Int) -> (from: Int, to: Int) {
        (from: now - max(1, days) * 86_400, to: now)
    }

    // MARK: - Mutations (returned, not applied)

    /// A fast started at `now` aiming for `targetMinutes` (nil — or non-positive — means no
    /// length). Kotlin twin: `FastingTimer.newFast`.
    public static func newFast(id: String, deviceId: String, now: Int,
                               targetMinutes: Int?) -> FastingWindow {
        FastingWindow(id: id, deviceId: deviceId, startTs: now,
                      targetMinutes: targetMinutes.flatMap { $0 > 0 ? $0 : nil }, createdTs: now)
    }

    /// How ending a fast went. `stopping` only ever answers `.kept`/`.dropped`; `.none` (no
    /// fast ran) is what the store layer returns before it calls `stopping`.
    /// Kotlin twin: `FastingTimer.StopOutcome`.
    public enum StopOutcome: Equatable, Sendable {
        /// The fast is kept, with its end.
        case kept(FastingWindow)
        /// Stopped within `minimumSeconds` of its start: removed, as if it never began.
        case dropped
        /// No fast ran.
        case none
    }

    /// Ends `fast` at `at` (never before its start). `.dropped` means the caller removes the
    /// row; `.kept` means the caller saves the returned copy.
    /// Kotlin twin: `FastingTimer.stopping`.
    public static func stopping(_ fast: FastingWindow, at: Int) -> StopOutcome {
        let end = max(at, fast.startTs)
        guard end - fast.startTs >= minimumSeconds else { return .dropped }
        var stopped = fast
        stopped.endTs = end
        stopped.mealAt = nil
        return .kept(stopped)
    }

    /// The first meal eaten during a fast whose question was not asked yet, kept so the next
    /// screen asks once whether it ended the fast. Returns the fast to save, or nil when nothing
    /// changed: the fast was already asked, a meal was already noted, or no logged meal falls in
    /// `[startTs, now + mealSlackSeconds]`. Kotlin twin: `FastingTimer.notingMeal`.
    public static func notingMeal(_ fast: FastingWindow, loggedAt: [Int], now: Int) -> FastingWindow? {
        guard !fast.endAsked, fast.mealAt == nil else { return nil }
        let during = loggedAt.filter { $0 >= fast.startTs && $0 <= now + mealSlackSeconds }
        guard let first = during.min() else { return nil }
        var next = fast
        next.mealAt = min(first, now)
        return next
    }

    /// Whether `fast`'s meal question waits to be asked: it still runs, was not asked, and a
    /// meal was noted. Kotlin twin: `FastingTimer.asksToEnd`.
    public static func asksToEnd(_ fast: FastingWindow) -> Bool {
        fast.endTs == nil && !fast.endAsked && fast.mealAt != nil
    }

    /// What answering the meal question writes. Kotlin twin: `FastingTimer.Answer`.
    public struct Answer: Equatable, Sendable {
        /// The fast to save (`endAsked` set, `mealAt` cleared).
        public let updated: FastingWindow
        /// When `endFast` was chosen, the instant to end it at — `min(mealAt ?? now, now)` —
        /// for the caller to run through `stopping` (a sub-minute fast can still drop).
        public let stopAt: Int?

        public init(updated: FastingWindow, stopAt: Int?) {
            self.updated = updated
            self.stopAt = stopAt
        }
    }

    /// The wearer's answer: `endAsked` is set either way so a fast is asked once.
    /// Kotlin twin: `FastingTimer.answering`.
    public static func answering(_ fast: FastingWindow, endFast: Bool, now: Int) -> Answer {
        var updated = fast
        let mealAt = updated.mealAt ?? now
        updated.endAsked = true
        updated.mealAt = nil
        return Answer(updated: updated, stopAt: endFast ? min(mealAt, now) : nil)
    }
}
