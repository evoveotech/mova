import Foundation

/// The measurement rules behind goal tracking: how a goal's "where am I now" number is derived.
///
/// PARTIAL PORT (spec 031): only the members the weight series composes — the plausibility
/// bounds, the dated/undated EWMA folds, and the reliability floor. The fork's full file also
/// carries the run/consistency/sleep/score windows, the weekly-execution rule and the plain
/// aggregates; those land with the goal-tracking spec that needs them.
///
/// Kotlin twin: `com.mova.analytics.GoalMeasure` (same members).
/// noop_forge source: `Packages/StrandAnalytics/…/GoalMeasure.swift`.
///
/// Nothing here reads a store or a clock: callers pass the values they already hold, pre-filtered
/// to the window they want (the window LENGTHS are defined here so both sides agree on them).
public enum GoalMeasure {

    // MARK: - Windows

    /// Weigh-ins older than this don't describe "now". Longer than the other windows because
    /// weighing in is sporadic for most people: a month of silence is normal, half a year is not.
    /// Kotlin twin: `GoalMeasure.WEIGHT_WINDOW_DAYS`.
    public static let weightWindowDays = 90

    /// Settings for a smoothed goal trend.
    /// Kotlin twin: `GoalMeasure`'s `TrendCfg`.
    public struct TrendCfg: Equatable, Sendable {
        /// Hard plausibility bounds. These reject garbage (a 0 kg sample, a pounds value mistaken for
        /// kg) — they are NOT there to police the metric itself.
        public let minVal: Double
        public let maxVal: Double
        /// Days for the centre to move half-way to a new, sustained level.
        public let halfLifeDays: Double
        public init(minVal: Double, maxVal: Double, halfLifeDays: Double) {
            self.minVal = minVal
            self.maxVal = maxVal
            self.halfLifeDays = halfLifeDays
        }
    }

    /// Body-weight trend config. A 10-day half-life is the usual trend-weight setting: it follows a
    /// real change within a couple of weeks while ignoring the 1-2 kg of daily water/food swing that
    /// makes a raw scale reading useless for judging a goal.
    /// Kotlin twin: `GoalMeasure.WEIGHT_TREND`.
    public static let weightTrend = TrendCfg(minVal: 25.0, maxVal: 400.0, halfLifeDays: 10.0)

    // MARK: - Smoothed trend

    /// A goal measurement plus whether it rests on enough data to judge.
    /// Kotlin twin: `GoalMeasure.Smoothed`.
    public struct Smoothed: Equatable, Sendable {
        /// The smoothed centre — the value a goal's progress and trend should be computed from.
        public let value: Double
        /// False while the baseline is still cold-starting. A caller should show the number but must
        /// not turn it into an "at risk" verdict yet.
        public let isReliable: Bool
        public init(value: Double, isReliable: Bool) {
            self.value = value
            self.isReliable = isReliable
        }
    }

    /// Nights before a trend is considered settled enough to judge a goal on.
    /// Kotlin twin: `GoalMeasure.TREND_RELIABLE_AFTER`.
    public static let trendReliableAfter = 4

    /// Smoothed centre of a measurement series, oldest → newest.
    ///
    /// A plain half-life EWMA over plausibility-bounded values, NOT `Baselines.foldHistory`, and the
    /// difference matters. `Baselines` is built for nightly physiology, where a value far from the
    /// baseline is a sensor artefact: past its `hardOutlierK × spread` gate it discards the reading
    /// entirely and does not fold it. On a flat series the spread sits on its floor, so that gate is
    /// tight — and because a rejected value also fails to widen the spread, a genuine step change gets
    /// rejected *permanently* and the trend freezes at the old level. For body weight the opposite
    /// assumption holds: a 3 kg move after a holiday, an illness or a new scale is real and must be
    /// followed. A goal number frozen at last month's weight is a worse failure than a noisy one.
    ///
    /// So: bounds reject only impossible values, and everything plausible is folded. One absurd
    /// morning still barely moves the result — with a 10-day half-life a single 6 kg spike shifts the
    /// centre by ~0.4 kg — while a sustained change is followed in full.
    /// Kotlin twin: `GoalMeasure.smoothedTrend`.
    public static func smoothedTrend(_ values: [Double], cfg: TrendCfg) -> Smoothed? {
        let centres = smoothedSeries(values, cfg: cfg)
        guard let last = centres.last else { return nil }
        return Smoothed(value: last, isReliable: centres.count >= trendReliableAfter)
    }

    /// The same fold as `smoothedTrend`, keeping EVERY intermediate centre rather than only the final
    /// one — oldest → newest, one entry per plausible input.
    ///
    /// For anything that fits a RATE rather than reading a level: `GoalMilestones.observedRatePerDay`
    /// documents that it wants the smoothed series ("so a day of water weight cannot tilt the fitted
    /// rate"), and a least-squares slope over raw scale readings is exactly the noise that contract
    /// exists to keep out. Sharing the fold with `smoothedTrend` is the point — a rate fitted through
    /// one smoothing and a level read from another would disagree about the same series.
    /// Kotlin twin: `GoalMeasure.smoothedSeries`.
    public static func smoothedSeries(_ values: [Double], cfg: TrendCfg) -> [Double] {
        let usable = values.filter { isPlausible($0, cfg: cfg) }
        guard let first = usable.first else { return [] }
        let lambda = 1.0 - pow(0.5, 1.0 / max(cfg.halfLifeDays, 0.5))
        var centre = first
        var centres = [first]
        for value in usable.dropFirst() {
            centre = lambda * value + (1.0 - lambda) * centre
            centres.append(centre)
        }
        return centres
    }

    /// Whether a raw reading is inside `cfg`'s plausibility bounds — i.e. whether the fold below will
    /// keep it. Public because a caller pairing values with DATES has to drop the same readings this
    /// does, or the two lists stop lining up: `smoothedSeries` returns one centre per *kept* value, so
    /// zipping it against unfiltered dates would silently shift every sample's date.
    /// Kotlin twin: `GoalMeasure.isPlausible`.
    public static func isPlausible(_ value: Double, cfg: TrendCfg) -> Bool {
        value >= cfg.minVal && value <= cfg.maxVal && value.isFinite
    }

    /// The fold for DATED readings, oldest → newest: the half-life counts days, not readings.
    ///
    /// The undated fold above decays once per reading, which is a daily half-life only for a series
    /// with a reading every day. Body weight is not one: weighed every few days, a reading from ten
    /// weeks ago still carried half its weight, and a weight-loss goal read 7 kg above the scale. Here
    /// each step decays by the days since the previous reading, so a gap of weeks lets the old level
    /// go and a single reading still moves the centre only a little. Readings closer than a day apart
    /// count as a day, so a second weigh-in on the same day is not dropped.
    /// Kotlin twin: `GoalMeasure.smoothedSeriesDated` — samples carry epoch-SECOND
    /// dates (`Double`).
    public static func smoothedSeries(dated samples: [(date: Date, value: Double)], cfg: TrendCfg) -> [Double] {
        let usable = samples.filter { isPlausible($0.value, cfg: cfg) }.sorted { $0.date < $1.date }
        guard let first = usable.first else { return [] }
        let halfLife = max(cfg.halfLifeDays, 0.5)
        var centre = first.value
        var previous = first.date
        var centres = [centre]
        for sample in usable.dropFirst() {
            let days = max(1, sample.date.timeIntervalSince(previous) / 86_400)
            let lambda = 1.0 - pow(0.5, days / halfLife)
            centre = lambda * sample.value + (1.0 - lambda) * centre
            centres.append(centre)
            previous = sample.date
        }
        return centres
    }

    /// `smoothedTrend` for dated readings, with the day-based fold.
    /// Kotlin twin: `GoalMeasure.smoothedTrendDated`.
    public static func smoothedTrend(dated samples: [(date: Date, value: Double)], cfg: TrendCfg) -> Smoothed? {
        let centres = smoothedSeries(dated: samples, cfg: cfg)
        guard let last = centres.last else { return nil }
        return Smoothed(value: last, isReliable: centres.count >= trendReliableAfter)
    }
}
