import Foundation
import WhoopProtocol

/// Wrap-aware step derivation from the strap's cumulative `step_motion_counter@57`, shared by the daily
/// total (`AnalyticsEngine.analyzeDay`) and any windowed total (a manual workout's `[start, end]`, #398).
///
/// `step_motion_counter@57` is a CUMULATIVE u16 motion counter: it climbs for both locomotion and some
/// non-step wrist motion, and wraps at 65536. On classed WHOOP 5/MG records, the increment ending at each
/// sample is counted only when the strap labels that sample walk (1) or run (2); still (0) and unknown are
/// rejected. A wholly unclassed legacy window retains the old counter-only estimate so pre-migration history
/// remains readable. The caller applies its per-user `stepTicksPerStep` calibration afterwards. The result is
/// still an estimate, not cloud/clinical parity.
///
/// Kept byte-for-byte in lockstep with the Kotlin twin `StepsCounter.stepsInWindow`.
public enum StepsCounter {
    private static let locomotionActivityClasses: Set<Int> = [1, 2]

    static func hasActivityClasses(_ samples: [StepSample]) -> Bool {
        samples.contains { $0.activityClass != nil }
    }

    /// Kotlin twin: `StepsCounter.shouldCountDelta`.
    static func shouldCountDelta(activityClass: Int?, hasActivityClasses: Bool) -> Bool {
        !hasActivityClasses || activityClass.map(locomotionActivityClasses.contains) == true
    }

    /// Absolute reboot/wrap guard, independent from the per-second plausibility gate below.
    public static let maxStepDelta = 512
    public static let maxTicksPerSecond = 4

    /// Kotlin twin: `StepsCounter.isPlausibleDelta`.
    static func isPlausibleDelta(previousTs: Int, currentTs: Int, delta: Int) -> Bool {
        guard delta >= 1, delta < maxStepDelta else { return false }
        let elapsed = currentTs - previousTs
        guard elapsed > 0 else { return false }
        let rateAllowance = elapsed >= maxStepDelta / maxTicksPerSecond
            ? maxStepDelta - 1
            : elapsed * maxTicksPerSecond
        return delta <= rateAllowance
    }

    /// Raw wrap-aware locomotion-tick total across `samples`. When any sample carries `activityClass`, each
    /// positive increment is attributed to the later sample and retained only for walk/run. When the whole
    /// window is legacy-unclassed, all valid increments retain the historical counter-only fallback. Sorts
    /// by `ts` internally and returns `nil` for fewer than two samples or no retained movement.
    public static func stepsInWindow(_ samples: [StepSample]) -> Int? {
        let sorted = samples.sorted { $0.ts < $1.ts }
        if sorted.count < 2 { return nil }
        let hasActivityClasses = hasActivityClasses(sorted)
        var total = 0
        for i in 1..<sorted.count {
            let delta = (sorted[i].counter - sorted[i - 1].counter) & 0xFFFF  // wrap-aware u16 increment
            let isLocomotion = shouldCountDelta(
                activityClass: sorted[i].activityClass,
                hasActivityClasses: hasActivityClasses)
            if isLocomotion && isPlausibleDelta(
                previousTs: sorted[i - 1].ts, currentTs: sorted[i].ts, delta: delta) {
                total += delta
            }
        }
        return total > 0 ? total : nil
    }

    // MARK: - Ticks-per-step auto-calibration

    /// One calibration day for the @57 divisor fit: the strap's raw locomotion-tick total (the
    /// `stepsInWindow` output BEFORE `stepTicksPerStep` divides it) and the phone's measured step
    /// count for the SAME day.
    public struct TickCalibrationPoint: Equatable {
        public let ticks: Double
        public let steps: Double
        public init(ticks: Double, steps: Double) { self.ticks = ticks; self.steps = steps }
    }

    /// The fitted personal divisor and how many usable overlap days fed it.
    public struct TickScaleFit: Equatable {
        /// Counter ticks per real step — the value `stepTicksPerStep` should carry.
        public let coefficient: Double
        /// How many usable overlap days entered the fit.
        public let sampleDays: Int
        public init(coefficient: Double, sampleDays: Int) {
            self.coefficient = coefficient; self.sampleDays = sampleDays
        }
    }

    /// A day must bank at least this many locomotion ticks AND this many phone steps for its
    /// ratio to enter the fit — a strap worn for an hour or a phone left at home yields a
    /// coverage artifact, not a gait constant. The same floor applies to both sides.
    public static let minTicksForFit = 200.0
    public static let minStepsForFit = 200.0
    /// The fit may only land inside the same range the manual stepper accepts (ProfileStore clamps
    /// 0.5–30 — a 5/MG counter overcount can reach ~24×), so a degenerate window can never write a
    /// divisor the UI itself would reject.
    public static let minFittedTicksPerStep = 0.5
    public static let maxFittedTicksPerStep = 30.0

    /// Whether a day's pair is usable for the fit: both halves banked past their floors.
    /// Byte-for-byte twin of Kotlin `StepsCounter.isUsableTickPoint`.
    static func isUsableTickPoint(_ point: TickCalibrationPoint) -> Bool {
        point.ticks >= minTicksForFit && point.steps >= minStepsForFit
    }

    /// How many of `points` have BOTH halves banked well enough to pin a ratio — the fit's input
    /// count, surfaced so the UI can report progress toward
    /// `StepsEstimateEngine.minCalibrationDays` even when no fit exists yet.
    /// Byte-for-byte twin of Kotlin `StepsCounter.usableTickCalibrationDays`.
    public static func usableTickCalibrationDays(_ points: [TickCalibrationPoint]) -> Int {
        points.filter(isUsableTickPoint).count
    }

    /// Fit the personal ticks-per-step divisor from days carrying BOTH a strap tick total and a
    /// phone step count. Robust like `StepsEstimateEngine.calibrate`: a weighted median of per-day
    /// `ticks / steps` ratios, so one odd day can't drag the divisor. Each day votes with weight
    /// `min(ticks, steps)` — the SMALLER side bounds how much overlap the pair actually covers, so
    /// a half-worn-strap day (low ticks) or a phone-left-home day (low steps) pins the ratio
    /// weakly instead of poisoning it. Returns nil under `StepsEstimateEngine.minCalibrationDays`
    /// usable days — the caller keeps the divisor already in force. Byte-for-byte twin of Kotlin
    /// `StepsCounter.fitTicksPerStep`.
    public static func fitTicksPerStep(_ points: [TickCalibrationPoint]) -> TickScaleFit? {
        let usable = points.filter(isUsableTickPoint)
        guard usable.count >= StepsEstimateEngine.minCalibrationDays else { return nil }
        let ratios = usable.map { $0.ticks / $0.steps }
        let weights = usable.map { min($0.ticks, $0.steps) }
        let k = StepsEstimateEngine.weightedMedian(ratios, weights: weights)
        guard k > 0 else { return nil }
        return TickScaleFit(coefficient: min(max(k, minFittedTicksPerStep), maxFittedTicksPerStep),
                            sampleDays: usable.count)
    }
}
