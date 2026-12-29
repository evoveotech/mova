import Foundation
import WhoopStore

/// Deterministic daily guidance — the Swift twin of Android's
/// `com.mova.analytics.recommendation.DailyRecommendations` (spec 019, accepted;
/// ported for spec 029 / roadmap F3).
///
/// Two versioned rules evaluated over import-verified sleep `Night` evidence:
/// `sleep-opportunity/1` (last night's asleep strictly below its imported need)
/// and `activity-check-in/1` (last night's HRV **and** resting HR both
/// WATCH/BAD against the same-source personal baseline). At most one result;
/// sleep ranks first because it needs fewer inferred inputs. Missing, stale,
/// ambiguous or implausible evidence always resolves `insufficient` — the card
/// withholds rather than guesses.
public enum DailyRecommendations {
    /// Kotlin twin: `DailyRecommendations.VERSION`. Bump in lockstep on both
    /// platforms when a rule's contract changes.
    public static let VERSION = 1

    /// One attributable main-sleep night of evidence. Kotlin twin:
    /// `DailyRecommendations.Night`. Timestamps are unix seconds;
    /// `wakeDay` is the wake-date `yyyy-MM-dd` (Kotlin `LocalDate`).
    public struct Night: Hashable, Sendable {
        public let sourceId: String
        public let wakeDay: String        // yyyy-MM-dd
        public let startedAt: Int         // unix seconds
        public let endedAt: Int           // unix seconds
        public let asleepMinutes: Double?
        public let needMinutes: Double?
        public let hrv: Double?
        public let restingHr: Int?
        public init(sourceId: String, wakeDay: String, startedAt: Int, endedAt: Int,
                    asleepMinutes: Double?, needMinutes: Double?,
                    hrv: Double?, restingHr: Int?) {
            self.sourceId = sourceId; self.wakeDay = wakeDay
            self.startedAt = startedAt; self.endedAt = endedAt
            self.asleepMinutes = asleepMinutes; self.needMinutes = needMinutes
            self.hrv = hrv; self.restingHr = restingHr
        }
    }

    /// Kotlin twin: `DailyRecommendations.Result` (sealed interface). The
    /// `activityCheckIn` payload carries the same fields Kotlin's
    /// `ActivityCheckIn` does: the night, the baseline period, and the two
    /// `Evidence.MetricVsBaseline` values.
    public enum Result: Equatable, Sendable {
        case insufficient
        case noMatch
        case sleepOpportunity(Night)
        case activityCheckIn(night: Night, baselineStart: String, baselineEnd: String,
                             hrv: ReadinessEngine.Evidence, restingHr: ReadinessEngine.Evidence)
    }

    /// Kotlin twin: `DailyRecommendations.evaluate`. `asOf` is unix seconds
    /// (Kotlin `Instant`), `guidanceDay` an `yyyy-MM-dd` key (`LocalDate`).
    public static func evaluate(asOf: Int, zone: TimeZone, guidanceDay: String,
                                observations: [Night]) -> Result {
        let usableNights = observations.filter {
            $0.startedAt < $0.endedAt && $0.endedAt <= asOf
                && dayKey($0.endedAt, zone: zone) == $0.wakeDay
        }.uniqued
        guard let current = usableNights.single(where: { $0.wakeDay == guidanceDay }) else {
            return .insufficient
        }
        // A competing future or differently attributed row makes the current join ambiguous.
        if Set(observations.filter { $0.wakeDay == guidanceDay }).count != 1 {
            return .insufficient
        }

        let sessionMinutes = Double(current.endedAt - current.startedAt) / 60.0
        let asleep = current.asleepMinutes.flatMap { $0 > 0 && $0 <= sessionMinutes ? $0 : nil }
        let need = current.needMinutes.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let sleepResolved = asleep != nil && need != nil
        // Kotlin `roundToInt` = `Math.round` = floor(x + 0.5) — ties UP, not
        // ties-to-even, so equality at displayed precision resolves no-match.
        if let asleep, let need,
           (asleep + 0.5).rounded(.down) < (need + 0.5).rounded(.down) {
            return .sleepOpportunity(current)
        }

        let baselineStart = dayMinus(guidanceDay, 30)
        let baselineEnd = dayMinus(guidanceDay, 1)
        let history = usableNights
            .filter {
                $0.sourceId == current.sourceId
                    && $0.wakeDay >= baselineStart && $0.wakeDay <= baselineEnd
            }
        let byDay = Dictionary(grouping: history, by: { $0.wakeDay })
        let baseline = byDay.values.compactMap { $0.count == 1 ? $0[0] : nil }
        let signals = ReadinessEngine.evaluate(
            days: (baseline + [current]).map { night in
                DailyMetric(
                    day: night.wakeDay,
                    totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil,
                    restingHr: night.restingHr.flatMap {
                        let limits = Baselines.restingHRCfg
                        return Double($0) >= limits.minVal && Double($0) <= limits.maxVal
                            ? $0 : nil
                    },
                    avgHrv: night.hrv.flatMap {
                        let limits = Baselines.readinessHRVLnCfg
                        let v = log($0)
                        return v >= limits.minVal && v <= limits.maxVal ? $0 : nil
                    },
                    recovery: nil, strain: nil, exerciseCount: nil
                )
            },
            today: guidanceDay
        ).signals.reduce(into: [String: ReadinessEngine.Signal]()) { $0[$1.key] = $1 }
        guard let hrv = signals["hrv"], let restingHr = signals["rhr"],
              let hrvEvidence = hrv.evidenceData, let restingHrEvidence = restingHr.evidenceData,
              case .metric = hrvEvidence, case .metric = restingHrEvidence
        else { return .insufficient }
        let adverse: Set<ReadinessEngine.Flag> = [.watch, .bad]
        if adverse.contains(hrv.flag) && adverse.contains(restingHr.flag) {
            return .activityCheckIn(night: current, baselineStart: baselineStart,
                                    baselineEnd: baselineEnd, hrv: hrvEvidence,
                                    restingHr: restingHrEvidence)
        }
        return sleepResolved ? .noMatch : .insufficient
    }

    /// The `yyyy-MM-dd` day of an epoch-seconds timestamp in `zone` — Kotlin
    /// `Instant.atZone(zone).toLocalDate()`.
    private static func dayKey(_ epochSeconds: Int, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let d = Date(timeIntervalSince1970: TimeInterval(epochSeconds))
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// `LocalDate.minusDays(_:)` on an `yyyy-MM-dd` key — pure calendar
    /// arithmetic, zone-free (fixed proleptic Gregorian, UTC anchor).
    private static func dayMinus(_ day: String, _ n: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var c = DateComponents()
        c.year = Int(day.prefix(4))
        c.month = Int(day.dropFirst(5).prefix(2))
        c.day = Int(day.suffix(2))
        guard let base = calendar.date(from: c),
              let shifted = calendar.date(byAdding: .day, value: -n, to: base) else {
            return day
        }
        let out = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", out.year ?? 0, out.month ?? 0, out.day ?? 0)
    }
}

private extension Array where Element == DailyRecommendations.Night {
    /// Kotlin `.distinct()` — preserves first-seen order.
    var uniqued: [DailyRecommendations.Night] {
        var seen = Set<DailyRecommendations.Night>()
        return filter { seen.insert($0).inserted }
    }

    /// Kotlin `.singleOrNull(predicate)` — the only match, or nil when zero or
    /// several match.
    func single(where predicate: (DailyRecommendations.Night) -> Bool)
        -> DailyRecommendations.Night? {
        var found: DailyRecommendations.Night?
        for element in self where predicate(element) {
            if found != nil { return nil }
            found = element
        }
        return found
    }
}

