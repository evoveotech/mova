import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Unified metric explanations (FR-003, spec 013 twin)
//
// One explanation model for every user-facing metric — name, unit/scale, method, direction and
// limitations — the same shape `com.mova.ui.MetricExplanationRegistry` carries on Android. MetricId
// string keys are byte-identical across platforms so a future sync payload or dedup key can carry
// them without a mapping table.
//
// Strings are stored as plain `String` English source text and rendered through
// `Text(LocalizedStringKey(_:))` at the view layer: the catalog key IS the English sentence, so any
// key already translated in the catalog (metric names like "Charge"/"Steps") localizes immediately
// and the rest render English until per-locale batches land — the same fallback Android ships for
// nine of its ten locales today.

/// Stable string key for a metric the explanation registry can describe.
enum MetricId: String, CaseIterable {
    case recovery, readiness, effort
    case sessionEffort = "session_effort"
    case acuteLoad = "acute_load"
    case chronicLoad = "chronic_load"
    case trainingBalance = "training_balance"
    case restScore = "rest_score"
    case sleepDuration = "sleep_duration"
    case timeInBed = "time_in_bed"
    case sleepEfficiency = "sleep_efficiency"
    case sleepStage = "sleep_stage"
    case sleepNeed = "sleep_need"
    case sleepDebt = "sleep_debt"
    case sleepConsistency = "sleep_consistency"
    case sleepNeedCoverage = "sleep_need_coverage"
    case restorativeSleepShare = "restorative_sleep_share"
    case hrv
    case restingHr = "resting_hr"
    case respiratoryRate = "respiratory_rate"
    case spo2
    case skinTemperature = "skin_temperature"
    case heartRate = "heart_rate"
    case heartRateZone = "heart_rate_zone"
    case percentMaxHr = "percent_max_hr"
    case maxHr = "max_hr"
    case averageHr = "average_hr"
    case peakHr = "peak_hr"
    case steps
    case stepsAverage30 = "steps_average_30"
    case activeEnergy = "active_energy"
    case bodyWeight = "body_weight"
    case hydration
    case stress
    case daytimeStress = "daytime_stress"
    case vo2Max = "vo2_max"
    case fitnessAge = "fitness_age"
    case vitality
    case energyIntake = "energy_intake"
    case protein, carbohydrate, fat, mood
    case sessionDuration = "session_duration"
    case sessionDistance = "session_distance"
    case sessionActiveEnergy = "session_active_energy"
    case sessionHr = "session_hr"
    case sessionSteps = "session_steps"
    case sessionCount = "session_count"
    case unrecognizedSeries = "unrecognized_series"
}

/// Whether "more" is good, bad, a target or context-dependent — FR-003 bans universal good/bad
/// labels on context metrics, so `.context` is the honest default.
enum MetricDirection { case higher, lower, target, context }

/// How the displayed reading came to exist. `imported` covers values written by a health-store or
/// file import; `estimated` is honest uncertainty — never papered over as measured.
enum MetricMethod { case measured, imported, calculated, estimated }

/// Why a number is absent or provisional. Rendered instead of a bare dash.
enum MetricAvailability { case available, missing, calibrating, permissionUnavailable }

/// A concrete piece of method evidence bound to one metric — the sheet prefers it over the generic
/// method label because "RMSSD from beat intervals during sleep" says what "Calculated" cannot.
enum MetricMethodEvidence: CaseIterable {
    case appleExportSdnn, sleepRmssd, unverifiedSpo2, localRecovery, localRespiration, deviceHeartRate

    var metric: MetricId {
        switch self {
        case .appleExportSdnn, .sleepRmssd: return .hrv
        case .unverifiedSpo2: return .spo2
        case .localRecovery: return .recovery
        case .localRespiration: return .respiratoryRate
        case .deviceHeartRate: return .heartRate
        }
    }
    var method: MetricMethod {
        switch self {
        case .appleExportSdnn: return .imported
        case .sleepRmssd, .localRecovery, .deviceHeartRate: return .calculated
        case .unverifiedSpo2, .localRespiration: return .estimated
        }
    }
    /// The one-line method detail (English source; catalog key at render).
    var detail: String {
        switch self {
        case .appleExportSdnn:
            return "Apple Health export import averages the day’s SDNN readings."
        case .sleepRmssd:
            return "MOVA calculates RMSSD from intervals between beats during sleep."
        case .unverifiedSpo2:
            return "Unverified strap estimate. Use care when comparing it with calibrated readings."
        case .localRecovery:
            return "MOVA compares overnight heart rate variability with a personal baseline and considers other usable inputs."
        case .localRespiration:
            return "MOVA estimates breaths per minute from changes in the intervals between beats during sleep and takes the median of usable session estimates."
        case .deviceHeartRate:
            return "The connected device reports heart rate. Its signal processing is undocumented."
        }
    }
}

/// Everything a screen knows about the specific reading being explained — the registry supplies the
/// generic text, the context supplies this reading's own facts. Fields stay plain strings because
/// the owning screen already formats its values and units.
struct MetricExplanationContext {
    var value: String? = nil
    var unit: String? = nil
    var period: String? = nil
    var source: String? = nil
    var method: MetricMethod? = nil
    var evidence: MetricMethodEvidence? = nil
    var baseline: String? = nil
    var limitation: String? = nil
    var availability: MetricAvailability = .available
    var stale: Bool = false
    var demo: Bool = false
    var title: String? = nil
    var methodDetail: String? = nil
    var sourceAccessNote: String? = nil

    init() {}

    /// Evidence counts only when it belongs to THIS metric and doesn't contradict a declared method —
    /// a caller passing `sleepRmssd` while explaining SpO₂ must not inherit it.
    func evidenceFor(_ metric: MetricId) -> MetricMethodEvidence? {
        guard let evidence, evidence.metric == metric else { return nil }
        if let method, evidence.method != method { return nil }
        return evidence
    }

    func methodFor(_ metric: MetricId) -> MetricMethod? {
        evidenceFor(metric)?.method ?? method
    }
}

/// One registry entry: the FR-003 field set for a metric.
struct MetricExplanation {
    let name: String
    let unit: String
    let meaning: String
    let interpretation: String
    var direction: MetricDirection = .context
    var limitation: String = "Interpret the value with its source and available coverage."
}

/// The explanation source of truth — Kotlin twin `com.mova.ui.MetricExplanationRegistry`.
/// Unmapped metric keys resolve to `.unrecognizedSeries`, which names its own gap honestly
/// ("undocumented") rather than faking an explanation.
enum MetricExplanationRegistry {

    static func explanation(for id: MetricId) -> MetricExplanation {
        switch id {
        case .unrecognizedSeries:
            return MetricExplanation(
                name: "Stored series",
                unit: "Unit unavailable",
                meaning: "Explore displays the stored readings for this series. The meaning of the readings is undocumented.",
                interpretation: "The unit, method and meaning of higher or lower readings depend on the source. These details are unavailable for this series.")
        case .recovery:
            return MetricExplanation(
                name: "Charge",
                unit: "Score from 0 to 100",
                meaning: "Summarizes readiness for the day.",
                interpretation: "Higher scores indicate greater readiness in the model.",
                direction: .higher)
        case .readiness:
            return MetricExplanation(
                name: "Readiness",
                unit: "Category",
                meaning: "Summarizes the available signals into a readiness category.",
                interpretation: "Read the category together with the signals that contributed to it.")
        case .effort:
            return MetricExplanation(
                name: "Effort",
                unit: "Score from 0 to 100 or 0 to 21, depending on display settings",
                meaning: "Summarizes modeled effort across the day.",
                interpretation: "Higher values mean more effort. Consider recent training and recovery.")
        case .sessionEffort:
            return MetricExplanation(
                name: "Session effort",
                unit: "Score from 0 to 100 or 0 to 21, depending on display settings",
                meaning: "Summarizes modeled effort within a workout.",
                interpretation: "Compare sessions in the context of their activity and duration.")
        case .acuteLoad:
            return MetricExplanation(
                name: "Acute load",
                unit: "Same scale as the daily Effort inputs",
                meaning: "Estimates recent training load using exponentially weighted daily Effort with a 7-day time constant.",
                interpretation: "Read it together with chronic load.")
        case .chronicLoad:
            return MetricExplanation(
                name: "Chronic load",
                unit: "Same scale as the daily Effort inputs",
                meaning: "Estimates longer-term training load using exponentially weighted daily Effort with a 42-day time constant.",
                interpretation: "Read it together with acute load.")
        case .trainingBalance:
            return MetricExplanation(
                name: "Training balance",
                unit: "Same scale as the daily Effort inputs",
                meaning: "Subtracts acute load from chronic load.",
                interpretation: "Interpret the difference in the context of recent training.")
        case .restScore:
            return MetricExplanation(
                name: "Rest",
                unit: "Score from 0 to 100",
                meaning: "Summarizes sleep performance for the recorded night.",
                interpretation: "Higher scores indicate greater sleep performance in the model.",
                direction: .higher)
        case .sleepDuration:
            return MetricExplanation(
                name: "Sleep duration",
                unit: "Time",
                meaning: "Shows the time asleep during the represented sleep period.",
                interpretation: "Consider how much sleep you needed and whether the record covers the whole period.")
        case .timeInBed:
            return MetricExplanation(
                name: "Time in bed",
                unit: "Time",
                meaning: "Shows the duration of the recorded in-bed interval.",
                interpretation: "Consider time asleep and awake within this interval.")
        case .sleepEfficiency:
            return MetricExplanation(
                name: "Sleep efficiency",
                unit: "Percent",
                meaning: "Shows the share of the in-bed interval spent asleep.",
                interpretation: "Consider the length and completeness of the sleep interval.")
        case .sleepStage:
            return MetricExplanation(
                name: "Sleep stage",
                unit: "Time or percentage",
                meaning: "Shows time or share attributed to a sleep stage.",
                interpretation: "Use stages to explore patterns across nights. Stage assignments may be uncertain.",
                limitation: "The available signals can make individual stages difficult to distinguish.")
        case .sleepNeed:
            return MetricExplanation(
                name: "Sleep need",
                unit: "Time",
                meaning: "Shows the sleep target estimated or supplied for the represented night.",
                interpretation: "Use it as context for that night’s sleep duration.",
                direction: .target)
        case .sleepDebt:
            return MetricExplanation(
                name: "Sleep debt",
                unit: "Time",
                meaning: "Summarizes estimated sleep shortfall over the period covered by the model.",
                interpretation: "Interpret it alongside recent sleep and the available history.")
        case .sleepConsistency:
            return MetricExplanation(
                name: "Sleep consistency",
                unit: "Percent",
                meaning: "Summarizes regularity of a sleep pattern.",
                interpretation: "Compare periods with similar coverage.")
        case .sleepNeedCoverage:
            return MetricExplanation(
                name: "Hours vs Needed",
                unit: "Percent",
                meaning: "Shows how much of the reference sleep duration you reached, capped at 100%.",
                interpretation: "This chart uses a reference derived from the available sleep history. The value indicates how close the night came to that reference.")
        case .restorativeSleepShare:
            return MetricExplanation(
                name: "Restorative Sleep",
                unit: "Percent",
                meaning: "The share of recorded sleep classified as deep or REM sleep.",
                interpretation: "Compare nights recorded with the same method. Sleep-stage estimates can differ by device and method.")
        case .hrv:
            return MetricExplanation(
                name: "Heart rate variability",
                unit: "Milliseconds",
                meaning: "Describes how much the time between heartbeats varies.",
                interpretation: "Compare readings made with the same method against your own history.",
                limitation: "Different variability methods can yield different values for the same recording.")
        case .restingHr:
            return MetricExplanation(
                name: "Resting heart rate",
                unit: "Beats per minute",
                meaning: "Shows heart rate during the source’s resting or sleep period.",
                interpretation: "Compare similar resting measurements against your own history.")
        case .respiratoryRate:
            return MetricExplanation(
                name: "Respiratory rate",
                unit: "Breaths per minute",
                meaning: "Shows how many breaths occur in a minute.",
                interpretation: "Compare similar measurements over time and consider changes in source.")
        case .spo2:
            return MetricExplanation(
                name: "Blood oxygen",
                unit: "Percent",
                meaning: "Shows the estimated oxygen saturation of the blood.",
                interpretation: "Consider the source, coverage and uncertainty of the reading.")
        case .skinTemperature:
            return MetricExplanation(
                name: "Skin temperature",
                unit: "Degrees or change in degrees",
                meaning: "Shows skin temperature or its change relative to a personal reference.",
                interpretation: "Check whether the displayed value is absolute or a deviation.")
        case .heartRate:
            return MetricExplanation(
                name: "Heart rate",
                unit: "Beats per minute",
                meaning: "Shows how many times the heart beats in a minute.",
                interpretation: "Interpret the reading in the context of rest or activity.")
        case .heartRateZone:
            return MetricExplanation(
                name: "Heart rate zone",
                unit: "Category",
                meaning: "Groups relative heart rate into intensity bands.",
                interpretation: "Use the zone together with the maximum heart rate behind it.")
        case .percentMaxHr:
            return MetricExplanation(
                name: "Percentage of maximum heart rate",
                unit: "Percent",
                meaning: "Expresses heart rate relative to the app’s current maximum heart rate setting or estimate.",
                interpretation: "Use it to describe relative intensity.")
        case .maxHr:
            return MetricExplanation(
                name: "Maximum heart rate reference",
                unit: "Beats per minute",
                meaning: "Shows the maximum heart rate used as a reference for relative intensity.",
                interpretation: "Its source matters when interpreting zones.")
        case .averageHr:
            return MetricExplanation(
                name: "Average heart rate",
                unit: "Beats per minute",
                meaning: "Shows a mean heart rate for the represented interval.",
                interpretation: "Consider the interval and sample coverage.")
        case .peakHr:
            return MetricExplanation(
                name: "Peak heart rate",
                unit: "Beats per minute",
                meaning: "Shows the highest heart rate reported for the represented interval.",
                interpretation: "Consider the interval and source.")
        case .steps:
            return MetricExplanation(
                name: "Steps",
                unit: "Count",
                meaning: "Counts or estimates steps for the selected day.",
                interpretation: "Compare days with similar coverage or use a personal activity target.")
        case .stepsAverage30:
            return MetricExplanation(
                name: "30-day average steps",
                unit: "Count",
                meaning: "Averages available daily totals over the 30 days ending on the selected day.",
                interpretation: "Consider the number of days with readings.")
        case .activeEnergy:
            return MetricExplanation(
                name: "Active energy",
                unit: "Kilocalories",
                meaning: "Shows the energy attributed to activity.",
                interpretation: "Consider activity and how the source obtained the value.")
        case .bodyWeight:
            return MetricExplanation(
                name: "Body weight",
                unit: "Kilograms or pounds",
                meaning: "Shows available body weight in the chosen display units.",
                interpretation: "Interpret changes using comparable measurements over time.")
        case .hydration:
            return MetricExplanation(
                name: "Hydration",
                unit: "Volume",
                meaning: "Shows recorded fluid intake and can compare it with a daily target.",
                interpretation: "Use the recorded amount in the context of your own target.",
                direction: .target)
        case .stress:
            return MetricExplanation(
                name: "Stress",
                unit: "Score",
                meaning: "Summarizes modeled physiological stress from available signals.",
                interpretation: "Consider activity, coverage and your personal reference where available.")
        case .daytimeStress:
            return MetricExplanation(
                name: "Daytime stress",
                unit: "Score from 0 to 3 or hours per band",
                meaning: "Shows modeled stress across scored waking hours.",
                interpretation: "Time in band covers the hours with usable estimates.")
        case .vo2Max:
            return MetricExplanation(
                name: "VO₂ max",
                unit: "Milliliters of oxygen per kilogram per minute",
                meaning: "Shows estimated or reported oxygen uptake capacity during exercise.",
                interpretation: "Compare results obtained with the same estimator or test.")
        case .fitnessAge:
            return MetricExplanation(
                name: "Fitness age",
                unit: "Years",
                meaning: "Compares fitness inputs with the values in an age-based model.",
                interpretation: "Read model bounds as limits. Treat the estimate as a fitness comparison.")
        case .vitality:
            return MetricExplanation(
                name: "Vitality",
                unit: "Score from 0 to 100",
                meaning: "Summarizes wellness inputs in an estimated index.",
                interpretation: "Higher scores describe the model’s own scale.",
                direction: .higher,
                limitation: "This estimate summarizes model inputs for wellness interpretation.")
        case .energyIntake:
            return MetricExplanation(
                name: "Energy intake",
                unit: "Kilocalories",
                meaning: "Shows food energy for the recorded period.",
                interpretation: "Interpret it with the completeness of the food log.")
        case .protein:
            return MetricExplanation(
                name: "Protein",
                unit: "Grams",
                meaning: "Shows recorded protein intake.",
                interpretation: "Consider the recorded period and your own goals.")
        case .carbohydrate:
            return MetricExplanation(
                name: "Carbohydrate",
                unit: "Grams",
                meaning: "Shows recorded carbohydrate intake.",
                interpretation: "Consider the recorded period and your own goals.")
        case .fat:
            return MetricExplanation(
                name: "Fat",
                unit: "Grams",
                meaning: "Shows recorded fat intake.",
                interpretation: "Consider the recorded period and your own goals.")
        case .mood:
            return MetricExplanation(
                name: "Mood",
                unit: "Rating out of 5",
                meaning: "Shows a self-reported mood rating.",
                interpretation: "Use it to observe patterns in your own ratings.")
        case .sessionDuration:
            return MetricExplanation(
                name: "Workout duration",
                unit: "Time",
                meaning: "Shows the time attributed to a workout.",
                interpretation: "Compare similar sessions and consider the recording method.")
        case .sessionDistance:
            return MetricExplanation(
                name: "Workout distance",
                unit: "Distance",
                meaning: "Shows the distance attributed to a workout.",
                interpretation: "Consider the activity and distance source.")
        case .sessionActiveEnergy:
            return MetricExplanation(
                name: "Workout active energy",
                unit: "Kilocalories",
                meaning: "Shows active energy attributed to a workout.",
                interpretation: "Compare sessions with the source and duration in mind.")
        case .sessionHr:
            return MetricExplanation(
                name: "Workout heart rate",
                unit: "Beats per minute",
                meaning: "Summarizes heart rate from the represented workout.",
                interpretation: "Consider whether the displayed value is an average or a peak.")
        case .sessionSteps:
            return MetricExplanation(
                name: "Workout steps",
                unit: "Count",
                meaning: "Shows the steps counted during this workout.",
                interpretation: "The count depends on available samples during the session. Use it to compare workouts of a similar type.")
        case .sessionCount:
            return MetricExplanation(
                name: "Workout count",
                unit: "Count",
                meaning: "Counts workouts in the represented period.",
                interpretation: "Compare progress with your goal and period, where configured.",
                direction: .target)
        }
    }
}

/// `MetricCatalog` key → the registry's stable id. Mirrors the Android `exploreMetricId` mapping;
/// an unknown key lands on `unrecognizedSeries`, which says "undocumented" rather than guessing.
func exploreMetricId(_ key: String) -> MetricId {
    switch key {
    case "recovery": return .recovery
    case "strain": return .effort
    case "sleep_performance", "sleep_score": return .restScore
    case "sleep_total_min": return .sleepDuration
    case "in_bed_min": return .timeInBed
    case "sleep_efficiency": return .sleepEfficiency
    case "sleep_deep_min", "sleep_rem_min", "sleep_light_min": return .sleepStage
    case "sleep_need_min": return .sleepNeed
    case "sleep_debt_min": return .sleepDebt
    case "sleep_consistency": return .sleepConsistency
    case "hours_vs_needed_pct": return .sleepNeedCoverage
    case "restorative_pct", "restorative_min": return .restorativeSleepShare
    case "hrv": return .hrv
    case "rhr": return .restingHr
    case "resp_rate": return .respiratoryRate
    case "spo2": return .spo2
    case "skin_temp": return .skinTemperature
    case "hr_zones_all_min", "hr_zones13_min", "hr_zones45_min": return .heartRateZone
    case "avg_hr": return .averageHr
    case "max_hr": return .peakHr
    case "steps", "steps_est": return .steps
    case "active_kcal", "energy_kcal": return .activeEnergy
    case "weight", "lean_mass": return .bodyWeight
    case "stress": return .daytimeStress
    case "vo2max", "vo2max_est": return .vo2Max
    case "fitness_age", "body_age": return .fitnessAge
    case "vitality": return .vitality
    case "calories_in": return .energyIntake
    case "protein_g": return .protein
    case "carbs_g": return .carbohydrate
    case "fat_g": return .fat
    case "mood": return .mood
    case "intensity_min", "strength_min": return .sessionDuration
    default: return .unrecognizedSeries
    }
}

// MARK: - Surface key mappings + context builders (Android twin helpers)

/// "Your Cards" vital-detail key → the registry's stable id; nil keeps the ⓘ off a detail the
/// registry cannot explain (Android `vitalDetailMetricId`, HealthVitalDetailLogic.kt).
func vitalDetailMetricId(_ key: String) -> MetricId? {
    switch key {
    case "recovery": return .recovery
    case "strain": return .effort
    case "rest": return .restScore
    case "hrv": return .hrv
    case "rhr": return .restingHr
    case "resp": return .respiratoryRate
    case "spo2": return .spo2
    case "skin": return .skinTemperature
    case "fitness_age": return .fitnessAge
    case "vitality": return .vitality
    case "vo2max_est": return .vo2Max
    case "steps_est": return .steps
    case "active_kcal": return .activeEnergy
    default: return nil
    }
}

/// Sleep metric-detail key → the registry's stable id (Android `sleepDetailMetricId`,
/// SleepMetricDetailLogic.kt).
func sleepDetailMetricId(_ key: String) -> MetricId? {
    switch key {
    case "performance": return .restScore
    case "efficiency": return .sleepEfficiency
    case "consistency": return .sleepConsistency
    case "hours_vs_needed": return .sleepNeedCoverage
    case "restorative": return .restorativeSleepShare
    case "respiratory": return .respiratoryRate
    case "sleep_debt": return .sleepDebt
    default: return nil
    }
}

/// Imported-source method qualifier (Android `importedMetricExplanationMethod`): only the two
/// health-aggregator sources carry `.imported`; strap and on-device sources leave method unset so a
/// measured reading is never labelled as an import.
func importedMetricExplanationMethod(_ rawSource: String?) -> MetricMethod? {
    guard rawSource == Repository.appleHealthSource || rawSource == Repository.healthConnectSource
    else { return nil }
    return .imported
}

/// A provenance label, or nil when the raw source id is not a KNOWN source — the Swift spelling of
/// Android's `provenanceDisplayLabel(...).takeIf { it is DisplayText.Resource }` in
/// `vitalDetailExplanation`, which drops the Dynamic(rawSource) fallback so an unrecognized id never
/// reads as a source name on the sheet.
private func knownProvenanceLabel(_ rawSource: String, deviceId: String) -> String? {
    let known = rawSource.hasPrefix(vo2MaxAttributionPrefix)
        || rawSource == spo2CandidateAttributionSource
        || rawSource.hasSuffix("-mova")
        || rawSource == deviceId
        || rawSource == Repository.whoopSource
        || rawSource == Repository.appleHealthSource
        || FusionSource(rawValue: rawSource) != nil
    return known ? TodayView.provenanceDisplayLabel(rawSource: rawSource, deviceId: deviceId) : nil
}

/// The sheet context for one windowed reading (Android `vitalDetailExplanation`): the formatted
/// reading, its period, unit, personal-baseline note and provenance label — the label kept ONLY for
/// a known source. `estimated` and the spo2-candidate token mark the method `.estimated`; the
/// candidate also attaches the unverified-SpO₂ evidence row. A missing value marks the metric
/// `.missing` so the sheet says unavailable rather than showing a dash as a reading.
func vitalDetailExplanation(
    value: String?,
    period: String? = nil,
    unit: String? = nil,
    baseline: String? = nil,
    rawSource: String? = nil,
    activeDeviceId: String = Repository.whoopSource,
    estimated: Bool = false
) -> MetricExplanationContext {
    let candidate = rawSource == spo2CandidateAttributionSource
    var c = MetricExplanationContext()
    c.value = value
    c.period = period
    c.unit = unit.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    c.baseline = baseline
    c.source = rawSource.flatMap { knownProvenanceLabel($0, deviceId: activeDeviceId) }
    c.method = (estimated || candidate) ? .estimated : importedMetricExplanationMethod(rawSource)
    c.evidence = candidate ? .unverifiedSpo2 : nil
    c.availability = value == nil ? .missing : .available
    return c
}

/// The sheet context for a workout row (Android `workoutExplanationContext`, WorkoutsScreen.kt).
/// The caller composes `period` as "YYYY-MM-DD · HH:mm-HH:mm" — the same `dateLabel`/`timeRangeLabel`
/// format the row itself shows. Source labels mirror the Android vocabulary; only the import-style
/// origins (Apple/Health-Connect, activity files, lifting imports) mark the method `.imported`, and
/// only when a reading exists.
func workoutExplanationContext(row: WorkoutRow, value: String?, period: String) -> MetricExplanationContext {
    var imported = false
    let source: String?
    switch WorkoutSource.classify(row.source) {
    case .manual:
        source = String(localized: "Manually logged workout")
    case .detected, .movaAuto:
        source = String(localized: "On-device")
    case .activityFile:
        source = String(localized: "Workout files"); imported = true
    case .lifting:
        source = String(localized: "Imported strength workout"); imported = true
    case .whoop:
        source = String(localized: "Whoop")
    case .apple:
        switch row.source.lowercased() {
        case Repository.appleHealthSource:
            source = String(localized: "Apple Health"); imported = true
        case Repository.healthConnectSource:
            source = String(localized: "Health Connect"); imported = true
        default:
            source = nil
        }
    }
    var c = vitalDetailExplanation(value: value, period: period)
    c.source = source
    c.method = (imported && value != nil) ? .imported : nil
#if DEBUG
    c.demo = AppleDemoSeeder.requested
#endif
    return c
}

/// Weekly digest metric → the registry's stable id (Android `weeklyExplanationMetric`).
func weeklyExplanationMetric(_ metric: WeeklyMetric) -> MetricId {
    switch metric {
    case .charge: return .recovery
    case .effort: return .effort
    case .rest: return .restScore
    case .hrv: return .hrv
    case .rhr: return .restingHr
    }
}

/// Reading context for a weekly-digest score card — the caller formats the mean in the metric's own
/// unit and supplies the Effort scale suffix when relevant (Android TrendsScreen `MetricReadingDetail`).
func weeklyExplanationContext(summary: WeeklyMetricSummary, weekStart: String, weekEnd: String,
                              meanText: String, effortUnit: String?) -> MetricExplanationContext {
    let hasReading = summary.thisWeek.n > 0
    var context = MetricExplanationContext()
    context.value = hasReading ? meanText : nil
    context.unit = effortUnit
    context.period = "\(weekStart) – \(weekEnd)"
    context.method = hasReading ? .calculated : nil
    context.availability = hasReading ? .available : .missing
    return context
}
