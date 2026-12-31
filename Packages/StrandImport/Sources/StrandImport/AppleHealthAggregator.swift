import Foundation

// MARK: - Daily aggregate model

/// One day's worth of Apple Health metrics, bucketed by the sample's own local
/// day (`start` shifted by `tzOffsetMin`). Mirrors the per-day shape the app
/// stores and charts alongside Whoop.
///
/// All `*Min` fields are minutes; energies are kcal; heart rates are count/min;
/// `spo2Pct` is a 0–100 percentage; `vo2max` is mL/kg/min.
public struct AppleDailyAggregate: Equatable, Sendable {
    /// `yyyy-MM-dd` in the sample's own UTC offset (local civil day).
    public let day: String

    // Cardio / respiratory means
    public let restingHr: Double?
    public let hrvSDNN: Double?
    public let spo2Pct: Double?
    public let respRate: Double?

    // Heart-rate stream
    public let avgHr: Double?
    public let maxHr: Double?
    public let walkingHr: Double?

    // Activity / fitness
    public let steps: Double?
    public let activeKcal: Double?
    public let basalKcal: Double?
    public let vo2max: Double?
    /// Activity-ring inputs: exercise minutes at/above a brisk walk, and the
    /// count of hours the wearer stood (0–12+). With `activeKcal` (Move) these
    /// are the raw materials of the three rings.
    public let exerciseMin: Double?
    public let standHours: Double?

    // Body composition (daily latest)
    public let weightKg: Double?
    public let bodyFatPct: Double?
    public let leanMassKg: Double?
    public let bmi: Double?

    // Sleep (minutes per stage), keyed by the wake day
    public let asleepMin: Double?
    public let deepMin: Double?
    public let remMin: Double?
    public let coreMin: Double?
    public let awakeMin: Double?
    public let inBedMin: Double?

    /// Nightly mean sleeping wrist temperature, ABSOLUTE °C (like the WHOOP CSV
    /// lane's `skinTempCelsius`, which lands in `skinTempDevC` under the same
    /// magnitude-distinguishes convention). Keyed by the WAKE day — see
    /// `wristWakeShiftS` — so it describes the same night as the stage totals.
    public let wristTempC: Double?

    public init(
        day: String,
        restingHr: Double? = nil,
        hrvSDNN: Double? = nil,
        spo2Pct: Double? = nil,
        respRate: Double? = nil,
        avgHr: Double? = nil,
        maxHr: Double? = nil,
        walkingHr: Double? = nil,
        steps: Double? = nil,
        activeKcal: Double? = nil,
        basalKcal: Double? = nil,
        vo2max: Double? = nil,
        exerciseMin: Double? = nil,
        standHours: Double? = nil,
        weightKg: Double? = nil,
        bodyFatPct: Double? = nil,
        leanMassKg: Double? = nil,
        bmi: Double? = nil,
        asleepMin: Double? = nil,
        deepMin: Double? = nil,
        remMin: Double? = nil,
        coreMin: Double? = nil,
        awakeMin: Double? = nil,
        inBedMin: Double? = nil,
        wristTempC: Double? = nil
    ) {
        self.day = day
        self.restingHr = restingHr
        self.hrvSDNN = hrvSDNN
        self.spo2Pct = spo2Pct
        self.respRate = respRate
        self.avgHr = avgHr
        self.maxHr = maxHr
        self.walkingHr = walkingHr
        self.steps = steps
        self.activeKcal = activeKcal
        self.basalKcal = basalKcal
        self.vo2max = vo2max
        self.exerciseMin = exerciseMin
        self.standHours = standHours
        self.weightKg = weightKg
        self.bodyFatPct = bodyFatPct
        self.leanMassKg = leanMassKg
        self.bmi = bmi
        self.asleepMin = asleepMin
        self.deepMin = deepMin
        self.remMin = remMin
        self.coreMin = coreMin
        self.awakeMin = awakeMin
        self.inBedMin = inBedMin
        self.wristTempC = wristTempC
    }
}

// MARK: - Aggregator

/// Turns a parsed Apple Health export into per-day aggregates.
public enum AppleHealthAggregator {

    // MARK: Type identifiers
    //
    // `HealthSample.type` is stored with the `HKQuantityTypeIdentifier` /
    // `HKCategoryTypeIdentifier` prefix already stripped (see
    // `AppleHealthImporter.stripPrefix`). We still accept the full identifier
    // form so callers feeding raw HK strings get the same mapping.

    static let restingHR = "RestingHeartRate"
    static let hrvSDNN = "HeartRateVariabilitySDNN"
    static let spo2 = "OxygenSaturation"
    static let respRate = "RespiratoryRate"
    static let walkingHR = "WalkingHeartRateAverage"
    static let heartRate = "HeartRate"
    static let stepCount = "StepCount"
    /// Activity-ring inputs (watchOS-computed): minutes at/above a brisk walk,
    /// and per-hour stand flags / minutes.
    static let exerciseTime = "AppleExerciseTime"
    static let standHour = "AppleStandHour"
    static let standTime = "AppleStandTime"
    static let activeEnergy = "ActiveEnergyBurned"
    static let basalEnergy = "BasalEnergyBurned"
    static let vo2max = "VO2Max"
    /// Sleeping wrist temperature (Series 8+/Ultra): absolute °C recorded only
    /// while the watch detects sleep — the Apple counterpart of Oura's nightly
    /// temperature track and WHOOP's skin temp.
    static let wristTemp = "AppleSleepingWristTemperature"
    static let bodyMass = "BodyMass"
    static let bodyFat = "BodyFatPercentage"
    static let leanMass = "LeanBodyMass"
    static let bodyMassIndex = "BodyMassIndex"

    /// Normalize a sample's `type` to the stripped HK identifier so matching
    /// works whether the caller passed `HeartRate` or
    /// `HKQuantityTypeIdentifierHeartRate`.
    static func normalizedType(_ raw: String) -> String {
        let prefixes = [
            "HKQuantityTypeIdentifier",
            "HKCategoryTypeIdentifier",
            "HKDataTypeIdentifier",
        ]
        for p in prefixes where raw.hasPrefix(p) {
            return String(raw.dropFirst(p.count))
        }
        return raw
    }

    /// Whether a HealthKit mass unit string denotes pounds (`lb`, `lbs`).
    /// HealthKit normally exports BodyMass/LeanBodyMass in kg, but guard against
    /// pound-denominated exports.
    static func unitLooksLikePounds(_ unit: String?) -> Bool {
        guard let u = unit?.lowercased() else { return false }
        return u == "lb" || u == "lbs" || u.contains("pound")
    }

    /// Whether a temperature unit string denotes Fahrenheit (`degF`). HealthKit
    /// exports `degC` by default but honours the user's locale.
    static func unitLooksLikeFahrenheit(_ unit: String?) -> Bool {
        guard let u = unit?.lowercased() else { return false }
        return u == "degf" || u.contains("fahr")
    }

    /// Wrist-temp samples are point reads spread through the night, so the
    /// usual start-bucket day would split one night across two civil days at
    /// midnight. Shifting each sample's END forward 6h keys the night by its
    /// WAKE day (evening onset and morning end both land on the same day) —
    /// the same convention `sleepDailyElected` uses for stage minutes.
    static let wristWakeShiftS: TimeInterval = 6 * 3600

    // MARK: Day bucketing

    /// `yyyy-MM-dd` for a UTC `Date` shifted into its own local offset.
    /// We add the offset to the UTC instant and read the calendar fields in
    /// UTC, which yields the civil (wall-clock) date the sample was recorded on.
    public static func localDay(_ utc: Date, tzOffsetMin: Int) -> String {
        let shifted = utc.addingTimeInterval(TimeInterval(tzOffsetMin * 60))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: - Sample daily aggregation

    /// Group `HealthSamples` by local day and apply the per-type reduction rules.
    ///
    /// This is the **batch** form. It is a thin wrapper over
    /// `AppleDailySampleAccumulator` so the running (incremental) fold and the
    /// batch fold share ONE set of reduction rules — the accumulator is the
    /// single source of truth. The streaming importer feeds samples one-by-one
    /// into the same accumulator so a multi-year export never has to hold the raw
    /// `[HealthSample]` array in RAM.
    public static func daily(samples: [HealthSample]) -> [AppleDailyAggregate] {
        var acc = AppleDailySampleAccumulator()
        for s in samples { acc.add(s) }
        return acc.finish()
    }

    // MARK: - Sleep daily aggregation

    /// A gap longer than this between consecutive staged intervals ends one
    /// session and opens the next (night vs. nap vs. next night). Two hours is
    /// deliberately wide: an overnight bathroom gap stays inside the session.
    static let sleepSessionGapS: TimeInterval = 2 * 3600

    /// Stage → canonical segment vocabulary: `deep`/`rem` keep their names;
    /// `core` and legacy `unspecified` → `"light"`; `awake` → `"wake"`;
    /// `inBed` / `unknown` → nil (schedule hints, never staged segments).
    static func sleepSegmentName(_ s: SleepStage) -> String? {
        switch s {
        case .asleepDeep:        return "deep"
        case .asleepREM:         return "rem"
        case .asleepCore, .asleepUnspecified: return "light"
        case .awake:             return "wake"
        case .inBed, .unknown:   return nil
        }
    }

    /// The shared election both `sleepSessions` (hypnograms) and
    /// `sleepDailyElected` (day totals) run, so the two can never disagree
    /// about which writer owned a night. Clusters staged intervals on the
    /// `<sleepSessionGapS` gap rule; each cluster elects ONE `sourceName` —
    /// the one covering the most staged (non-wake) minutes — so a watch
    /// stream overlapping a third-party tracker can't smear two hypnograms
    /// into one session, and a phone's in-bed rows never outrank the watch's
    /// staged ones. Kotlin twin: `electDominantSleepSources` in
    /// `HealthConnectImporter.kt`.
    static func electedSleepClusters(
        _ intervals: [SleepStageInterval]
    ) -> [(winner: String, owned: [SleepStageInterval])] {
        let staged = intervals.filter { sleepSegmentName($0.stage) != nil }
            .sorted { $0.start < $1.start }
        var clusters: [[SleepStageInterval]] = []
        var clusterEnd: Date?
        for iv in staged {
            if let end = clusterEnd, iv.start.timeIntervalSince(end) <= Self.sleepSessionGapS {
                clusters[clusters.count - 1].append(iv)
                clusterEnd = max(end, iv.end)
            } else {
                clusters.append([iv])
                clusterEnd = iv.end
            }
        }

        var elected: [(winner: String, owned: [SleepStageInterval])] = []
        for cluster in clusters {
            // Elect the single source covering the most ASLEEP minutes (wake
            // intervals don't stake a claim — a tracker writing only "awake"
            // rows must not beat the watch's staged night).
            var stagedMinBySource: [String: Double] = [:]
            for iv in cluster {
                let src = iv.sourceName ?? ""
                let w = iv.stage == .awake ? 0.0 : max(0, iv.end.timeIntervalSince(iv.start)) / 60.0
                stagedMinBySource[src, default: 0] += w
            }
            guard let winner = stagedMinBySource.max(by: { $0.value < $1.value })?.key else { continue }
            let owned = cluster.filter { ($0.sourceName ?? "") == winner }
                .sorted { $0.start < $1.start }
            elected.append((winner: winner, owned: owned))
        }
        return elected
    }

    /// Per-day sleep totals restricted to the writer that WON each night —
    /// summing every writer double-counts when two apps stage the same night
    /// (e.g. a tracker app mirroring watch stages into Health), so the day
    /// totals run the same election the session lane does. Each cluster lands
    /// wholly on the wake day of its last staged interval — the same
    /// `dayOf(endTime)` key Health Connect records take — and contributes only
    /// the winning `sourceName`'s minutes. `inBed` counts only when its source
    /// won a cluster that day; an in-bed-only day emits no row (it never was a
    /// claimed sleep). `asleep = core + deep + rem` (+ any legacy "asleep
    /// unspecified" intervals, which Apple emitted before staged sleep).
    public static func sleepDailyElected(
        _ intervals: [SleepStageInterval]
    ) -> [String: (asleep: Double, deep: Double, rem: Double, core: Double, awake: Double, inBed: Double)] {
        struct Night {
            var deep = 0.0, rem = 0.0, core = 0.0, unspecified = 0.0, awake = 0.0, inBed = 0.0
        }
        var byDay: [String: Night] = [:]
        var winnersByDay: [String: Set<String>] = [:]

        for (winner, owned) in electedSleepClusters(intervals) {
            guard let lastIv = owned.max(by: { $0.end < $1.end }) else { continue }
            let day = localDay(lastIv.end, tzOffsetMin: lastIv.tzOffsetMin)
            var n = byDay[day] ?? Night()
            for iv in owned {
                let minutes = max(0, iv.end.timeIntervalSince(iv.start)) / 60.0
                switch iv.stage {
                case .asleepDeep:        n.deep += minutes
                case .asleepREM:         n.rem += minutes
                case .asleepCore:        n.core += minutes
                case .asleepUnspecified: n.unspecified += minutes
                case .awake:             n.awake += minutes
                case .inBed, .unknown:   break
                }
            }
            // An all-"wake" cluster claims no sleep: `sleepSessions` drops it,
            // so the totals lane must too or the two would disagree.
            guard n.deep + n.rem + n.core + n.unspecified > 0 else { continue }
            byDay[day] = n
            winnersByDay[day, default: []].insert(winner)
        }

        // inBed rows are schedule hints kept per-interval on their own end-day,
        // but only from a source that actually won a cluster that day — a
        // bedtime-schedule writer that never staged a night adds nothing.
        for iv in intervals where iv.stage == .inBed {
            let day = localDay(iv.end, tzOffsetMin: iv.tzOffsetMin)
            guard winnersByDay[day]?.contains(iv.sourceName ?? "") == true,
                  var n = byDay[day] else { continue }
            n.inBed += max(0, iv.end.timeIntervalSince(iv.start)) / 60.0
            byDay[day] = n
        }

        var out: [String: (asleep: Double, deep: Double, rem: Double, core: Double, awake: Double, inBed: Double)] = [:]
        for (day, n) in byDay {
            out[day] = (asleep: n.core + n.deep + n.rem + n.unspecified,
                        deep: n.deep, rem: n.rem, core: n.core, awake: n.awake, inBed: n.inBed)
        }
        return out
    }

    /// Collapse raw `SleepAnalysis` intervals into per-night sessions carrying a
    /// staged segment timeline — the Apple lane's equivalent of the Fitbit
    /// `levels.data` hypnogram `WearableImporter` persists, so `SleepMerge`'s
    /// imported-over-computed rule and the Sleep screens see a real hypnogram
    /// for watch-only nights instead of stage-minute totals only.
    ///
    /// Rules, all honest-data:
    /// - `inBed` / `unknown` records are schedule hints, not detected stages —
    ///   excluded from segments. A cluster with no asleep-stage interval emits
    ///   no session (an in-bed-only night is not a claimed sleep).
    /// - Each cluster elects ONE `sourceName` (see `electedSleepClusters`).
    public static func sleepSessions(from intervals: [SleepStageInterval]) -> [WearableSleepSession] {
        var sessions: [WearableSleepSession] = []
        for (_, owned) in electedSleepClusters(intervals) {
            var segments: [WearableSleepStageInterval] = []
            for iv in owned {
                guard let name = sleepSegmentName(iv.stage), iv.end > iv.start else { continue }
                segments.append(WearableSleepStageInterval(stage: name, start: iv.start, end: iv.end))
            }
            let asleepMin = segments.filter { $0.stage != "wake" }
                .reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 60.0 }
            guard asleepMin > 0, let start = segments.first?.start,
                  let end = segments.map(\.end).max() else { continue }
            sessions.append(WearableSleepSession(start: start, end: end, stages: segments))
        }
        return sessions.sorted { $0.start < $1.start }
    }

    // MARK: - Full merge

    /// Full merge of sample-daily + sleep-daily into `[AppleDailyAggregate]`,
    /// one row per day present in either source, sorted ascending by day.
    public static func aggregate(_ result: AppleHealthImportResult) -> [AppleDailyAggregate] {
        // When the importer pre-aggregated the samples incrementally (bounded
        // memory — issue #355), `sampleDailies` is already populated and the raw
        // `samples` array may have been dropped. Use the pre-aggregated form in
        // that case; otherwise fall back to folding the raw samples here (the
        // path tests take when they construct a result from raw `samples`). An
        // empty export leaves both empty → daily([]) → [] — fine.
        let sampleDaily = result.sampleDailies.isEmpty
            ? daily(samples: result.samples)
            : result.sampleDailies
        let sleep = sleepDailyElected(result.sleepIntervals)

        var byDay: [String: AppleDailyAggregate] = [:]
        for d in sampleDaily { byDay[d.day] = d }

        // Union of days from both sources.
        var days = Set(byDay.keys)
        days.formUnion(sleep.keys)

        let merged: [AppleDailyAggregate] = days.map { day in
            let base = byDay[day]
            let s = sleep[day]
            return AppleDailyAggregate(
                day: day,
                restingHr: base?.restingHr,
                hrvSDNN: base?.hrvSDNN,
                spo2Pct: base?.spo2Pct,
                respRate: base?.respRate,
                avgHr: base?.avgHr,
                maxHr: base?.maxHr,
                walkingHr: base?.walkingHr,
                steps: base?.steps,
                activeKcal: base?.activeKcal,
                basalKcal: base?.basalKcal,
                vo2max: base?.vo2max,
                exerciseMin: base?.exerciseMin,
                standHours: base?.standHours,
                weightKg: base?.weightKg,
                bodyFatPct: base?.bodyFatPct,
                leanMassKg: base?.leanMassKg,
                bmi: base?.bmi,
                asleepMin: s?.asleep,
                deepMin: s?.deep,
                remMin: s?.rem,
                coreMin: s?.core,
                awakeMin: s?.awake,
                inBedMin: s?.inBed,
                wristTempC: base?.wristTempC
            )
        }
        return merged.sorted { $0.day < $1.day }
    }

    // MARK: - Metric point flattening

    /// Flatten daily aggregates into generic `(day, key, value)` metric points
    /// for the metricSeries store. Only present (non-nil) values are emitted.
    /// Keys are stable, snake_case identifiers.
    public static func metricPoints(_ daily: [AppleDailyAggregate]) -> [(day: String, key: String, value: Double)] {
        var out: [(day: String, key: String, value: Double)] = []
        for d in daily {
            func add(_ key: String, _ value: Double?) {
                if let v = value { out.append((day: d.day, key: key, value: v)) }
            }
            add("resting_hr", d.restingHr)
            add("hrv", d.hrvSDNN)
            add("spo2", d.spo2Pct)
            add("resp_rate", d.respRate)
            add("avg_hr", d.avgHr)
            add("max_hr", d.maxHr)
            add("walking_hr", d.walkingHr)
            add("steps", d.steps)
            add("active_kcal", d.activeKcal)
            add("basal_kcal", d.basalKcal)
            add("vo2max", d.vo2max)
            add("exercise_min", d.exerciseMin)
            add("stand_hours", d.standHours)
            add("weight", d.weightKg)
            add("body_fat", d.bodyFatPct)
            add("lean_mass", d.leanMassKg)
            add("bmi", d.bmi)
            add("asleep_min", d.asleepMin)
            add("deep_min", d.deepMin)
            add("rem_min", d.remMin)
            add("core_min", d.coreMin)
            add("awake_min", d.awakeMin)
            add("in_bed_min", d.inBedMin)
            add("skin_temp", d.wristTempC)
        }
        return out
    }
}

// MARK: - Incremental (bounded-memory) sample accumulator

/// A running, O(days)-memory accumulator that produces output **identical** to
/// `AppleHealthAggregator.daily(samples:)` without ever holding the raw
/// `[HealthSample]` array.
///
/// WHY this exists (issue #355): a multi-year Apple Health export with
/// Apple-Watch continuous heart-rate is millions of `HealthSample` structs —
/// hundreds of MB to >1 GB — which iOS jetsam-kills mid-import. The streaming
/// SAX importer feeds each parsed sample straight into this accumulator and (on
/// the app path) drops the raw struct, so peak memory is bounded to the number
/// of distinct civil days, not the number of samples.
///
/// It mirrors `daily(samples:)` EXACTLY: same `normalizedType` + per-type switch,
/// the same spo2/bodyFat fraction (0..1→percent) guards, the same pounds→kg unit
/// check, the same "latest by `end`" rule for vo2/weight/bodyFat/lean/bmi, the
/// same first-seen-day order preservation, and the same final
/// `sorted { $0.day < $1.day }`. `daily(samples:)` is implemented as a thin loop
/// over this type, so the existing `AppleHealthAggregatorTests` keep validating
/// both the batch and incremental paths at once.
public struct AppleDailySampleAccumulator {

    /// Per-day running state. Means are kept as (sum, count) — no per-sample
    /// arrays — and max as a running maximum, so memory is O(days).
    private struct DayAcc {
        // Means: running sum + count.
        var restingSum = 0.0; var restingN = 0
        var hrvSum = 0.0;     var hrvN = 0
        var spo2Sum = 0.0;    var spo2N = 0
        var respSum = 0.0;    var respN = 0
        var walkingSum = 0.0; var walkingN = 0
        var hrSum = 0.0;      var hrN = 0
        // HeartRate max (running).
        var hrMax: Double?
        // Sums + presence flags.
        // #589: per-SOURCE step sums. Apple Health keeps overlapping step samples from EACH device
        // (an iPhone AND an Apple Watch both count the same walk); summing across sources double-counts
        // (~2x). We sum WITHIN a source but take the MAX source per day at finish() — the de-overlap
        // Apple's own Health app shows instead of a raw sum.
        var stepsBySource: [String: Double] = [:]
        var active = 0.0; var hasActive = false
        var basal = 0.0;  var hasBasal = false
        // Activity-ring inputs (single writer — watchOS computes them).
        var exercise = 0.0; var hasExercise = false
        var standH = 0.0;   var hasStandH = false
        var standT = 0.0;   var hasStandT = false
        // Latest-by-end values.
        var vo2: Double?;     var vo2At: Date?
        var weight: Double?;  var weightAt: Date?
        var bodyFat: Double?; var bodyFatAt: Date?
        var lean: Double?;    var leanAt: Date?
        var bmi: Double?;     var bmiAt: Date?
    }

    private var byDay: [String: DayAcc] = [:]
    /// Wrist-temp nightly means (sum,n), keyed by the WAKE day — a different day
    /// key from `byDay` (see `wristWakeShiftS`), so it accumulates separately.
    private var wristByDay: [String: (sum: Double, n: Int)] = [:]
    /// Preserve first-seen day order for deterministic output before the sort
    /// (mirrors `daily(samples:)`'s `order` array).
    private var order: [String] = []

    public init() {}

    /// Fold one sample into the running per-day state. Applies the SAME
    /// reduction rules as `AppleHealthAggregator.daily(samples:)`.
    public mutating func add(_ s: HealthSample) {
        let type = AppleHealthAggregator.normalizedType(s.type)
        let day = AppleHealthAggregator.localDay(s.start, tzOffsetMin: s.tzOffsetMin)
        if byDay[day] == nil {
            byDay[day] = DayAcc()
            order.append(day)
        }

        switch type {
        case AppleHealthAggregator.restingHR:
            if let v = s.value { byDay[day]!.restingSum += v; byDay[day]!.restingN += 1 }
        case AppleHealthAggregator.hrvSDNN:
            if let v = s.value { byDay[day]!.hrvSum += v; byDay[day]!.hrvN += 1 }
        case AppleHealthAggregator.spo2:
            if let v = s.value {
                // Detect fraction (0..1) → percent. The importer already scales
                // OxygenSaturation by 100, but defend against raw fractional
                // values here too. (Identical to daily().)
                let pct = (v > 0 && v <= 1.0) ? v * 100.0 : v
                byDay[day]!.spo2Sum += pct; byDay[day]!.spo2N += 1
            }
        case AppleHealthAggregator.respRate:
            if let v = s.value { byDay[day]!.respSum += v; byDay[day]!.respN += 1 }
        case AppleHealthAggregator.walkingHR:
            if let v = s.value { byDay[day]!.walkingSum += v; byDay[day]!.walkingN += 1 }
        case AppleHealthAggregator.heartRate:
            if let v = s.value {
                byDay[day]!.hrSum += v; byDay[day]!.hrN += 1
                if let m = byDay[day]!.hrMax { byDay[day]!.hrMax = Swift.max(m, v) }
                else { byDay[day]!.hrMax = v }
            }
        case AppleHealthAggregator.stepCount:
            // Sum WITHIN a source, never across sources (iPhone + Watch overlap → double-count). (#589)
            if let v = s.value { byDay[day]!.stepsBySource[s.sourceName ?? "", default: 0] += v }
        case AppleHealthAggregator.activeEnergy:
            if let v = s.value { byDay[day]!.active += v; byDay[day]!.hasActive = true }
        case AppleHealthAggregator.basalEnergy:
            if let v = s.value { byDay[day]!.basal += v; byDay[day]!.hasBasal = true }
        case AppleHealthAggregator.exerciseTime:
            if let v = s.value { byDay[day]!.exercise += v; byDay[day]!.hasExercise = true }
        case AppleHealthAggregator.standHour:
            if let v = s.value { byDay[day]!.standH += v; byDay[day]!.hasStandH = true }
        case AppleHealthAggregator.standTime:
            if let v = s.value { byDay[day]!.standT += v; byDay[day]!.hasStandT = true }
        case AppleHealthAggregator.vo2max:
            if let v = s.value {
                let acc = byDay[day]!
                if acc.vo2 == nil || (acc.vo2At ?? .distantPast) <= s.end {
                    byDay[day]!.vo2 = v
                    byDay[day]!.vo2At = s.end
                }
            }
        case AppleHealthAggregator.bodyMass:
            if let v = s.value {
                // HealthKit stores BodyMass in kg by default. If the unit looks
                // like pounds, convert to kg; otherwise assume kg.
                let kg = AppleHealthAggregator.unitLooksLikePounds(s.unit) ? v * 0.453592 : v
                let acc = byDay[day]!
                if acc.weight == nil || (acc.weightAt ?? .distantPast) <= s.end {
                    byDay[day]!.weight = kg
                    byDay[day]!.weightAt = s.end
                }
            }
        case AppleHealthAggregator.bodyFat:
            if let v = s.value {
                // HealthKit stores a 0..1 fraction → percent. Defend against
                // already-percent values the same way SpO2 does.
                let pct = (v > 0 && v <= 1.0) ? v * 100.0 : v
                let acc = byDay[day]!
                if acc.bodyFat == nil || (acc.bodyFatAt ?? .distantPast) <= s.end {
                    byDay[day]!.bodyFat = pct
                    byDay[day]!.bodyFatAt = s.end
                }
            }
        case AppleHealthAggregator.leanMass:
            if let v = s.value {
                let kg = AppleHealthAggregator.unitLooksLikePounds(s.unit) ? v * 0.453592 : v
                let acc = byDay[day]!
                if acc.lean == nil || (acc.leanAt ?? .distantPast) <= s.end {
                    byDay[day]!.lean = kg
                    byDay[day]!.leanAt = s.end
                }
            }
        case AppleHealthAggregator.bodyMassIndex:
            if let v = s.value {
                let acc = byDay[day]!
                if acc.bmi == nil || (acc.bmiAt ?? .distantPast) <= s.end {
                    byDay[day]!.bmi = v
                    byDay[day]!.bmiAt = s.end
                }
            }
        case AppleHealthAggregator.wristTemp:
            if let v = s.value {
                // Wake-day key: shift 6h so the whole night (evening onset through
                // morning end) lands on the day the wearer woke — the same day the
                // stage totals describe. °F exports convert to °C.
                let c = AppleHealthAggregator.unitLooksLikeFahrenheit(s.unit) ? (v - 32.0) * 5.0 / 9.0 : v
                let wday = AppleHealthAggregator.localDay(
                    s.end.addingTimeInterval(AppleHealthAggregator.wristWakeShiftS),
                    tzOffsetMin: s.tzOffsetMin)
                var w = wristByDay[wday] ?? (0, 0)
                w.sum += c; w.n += 1
                wristByDay[wday] = w
            }
        default:
            break
        }
    }

    /// Emit the per-day aggregates (mean = sum/count, running max, sums, latest),
    /// in first-seen order then sorted ascending by day — identical to
    /// `daily(samples:)`.
    public func finish() -> [AppleDailyAggregate] {
        func mean(_ sum: Double, _ n: Int) -> Double? { n == 0 ? nil : sum / Double(n) }

        var result: [AppleDailyAggregate] = order.map { day in
            let a = byDay[day]!
            let w = wristByDay[day]
            return AppleDailyAggregate(
                day: day,
                restingHr: mean(a.restingSum, a.restingN),
                hrvSDNN: mean(a.hrvSum, a.hrvN),
                spo2Pct: mean(a.spo2Sum, a.spo2N),
                respRate: mean(a.respSum, a.respN),
                avgHr: mean(a.hrSum, a.hrN),
                maxHr: a.hrMax,
                walkingHr: mean(a.walkingSum, a.walkingN),
                steps: a.stepsBySource.isEmpty ? nil : a.stepsBySource.values.max(),   // #589 max source, not cross-source sum
                activeKcal: a.hasActive ? a.active : nil,
                basalKcal: a.hasBasal ? a.basal : nil,
                vo2max: a.vo2,
                exerciseMin: a.hasExercise ? a.exercise : nil,
                // Stand hours: prefer the per-hour flags; fall back to stand
                // minutes/60 when an export only carries AppleStandTime.
                standHours: a.hasStandH ? a.standH : (a.hasStandT ? a.standT / 60.0 : nil),
                weightKg: a.weight,
                bodyFatPct: a.bodyFat,
                leanMassKg: a.lean,
                bmi: a.bmi,
                wristTempC: mean(w?.sum ?? 0, w?.n ?? 0)
            )
        }
        // Wrist-temp-only days (a wake day the start-keyed fold never saw — it
        // can't happen in practice since temp implies other samples, but keep
        // the union honest anyway).
        let seen = Set(order)
        for (day, w) in wristByDay where !seen.contains(day) {
            result.append(AppleDailyAggregate(day: day, wristTempC: w.sum / Double(w.n)))
        }
        return result.sorted { $0.day < $1.day }
    }
}
