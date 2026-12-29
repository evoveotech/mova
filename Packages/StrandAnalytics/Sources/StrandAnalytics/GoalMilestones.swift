import Foundation

/// Where a goal stands against its plan: the fitted-rate math `WeightTrendSummary` composes.
///
/// PARTIAL PORT (spec 031): only the rate fit — `Course`/`Verdict`/`course(...)` (planned-vs-
/// observed verdicts, projection horizon) is goal-surface work that lands with its own spec.
///
/// Kotlin twin: `com.mova.analytics.GoalMilestones` (same members; `Sample.date` is an
/// epoch-SECOND `Double`).
/// noop_forge source: `Packages/StrandAnalytics/…/GoalMilestones.swift`.
public enum GoalMilestones {

    /// Days of history the rate fit needs before it says anything.
    /// Kotlin twin: `GoalMilestones.MINIMUM_RATE_DAYS`.
    public static let minimumRateDays = 14
    /// Distinct measurements the rate fit needs. Two points through noise is a line, not a trend.
    /// Kotlin twin: `GoalMilestones.MINIMUM_RATE_POINTS`.
    public static let minimumRatePoints = 8
    /// Window the observed rate is fitted over.
    /// Kotlin twin: `GoalMilestones.RATE_WINDOW_DAYS`.
    public static let rateWindowDays = 28

    /// One dated measurement. Callers pass the SMOOTHED series where one exists (`GoalMeasure`), so a
    /// day of water weight cannot tilt the fitted rate.
    /// Kotlin twin: `GoalMilestones.Sample`.
    public struct Sample: Equatable, Sendable {
        public let date: Date
        public let value: Double
        public init(date: Date, value: Double) {
            self.date = date
            self.value = value
        }
    }

    /// Least-squares slope in units per day over the recent window. Nil when the window is too short
    /// or too sparse to fit a line worth trusting.
    /// `minimumPoints` lets a sparse series (runs, body measurements) fit with fewer readings than the
    /// daily weight series the default is set for.
    /// Kotlin twin: `GoalMilestones.observedRatePerDay`.
    public static func observedRatePerDay(series: [Sample], now: Date,
                                          windowDays: Int = rateWindowDays,
                                          minimumPoints: Int = minimumRatePoints) -> Double? {
        let cutoff = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let window = series.filter { $0.date >= cutoff && $0.date <= now && $0.value.isFinite }
            .sorted { $0.date < $1.date }
        guard window.count >= minimumPoints,
              let first = window.first, let last = window.last else { return nil }
        let spanDays = last.date.timeIntervalSince(first.date) / 86_400
        // A window of N days holds readings on N days, which span N - 1 days. Demanding the full
        // `minimumRateDays` from the 14-day window asked for more than it can hold, so it never fit.
        let requiredSpanDays = min(Double(minimumRateDays), Double(windowDays - 1))
        guard spanDays >= requiredSpanDays else { return nil }

        let xs = window.map { $0.date.timeIntervalSince(first.date) / 86_400 }
        let ys = window.map(\.value)
        let n = Double(window.count)
        let meanX = xs.reduce(0, +) / n
        let meanY = ys.reduce(0, +) / n
        var numerator = 0.0
        var denominator = 0.0
        for (x, y) in zip(xs, ys) {
            numerator += (x - meanX) * (y - meanY)
            denominator += (x - meanX) * (x - meanX)
        }
        guard denominator > 1e-9 else { return nil }
        return numerator / denominator
    }
}
