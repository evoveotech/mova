import SwiftUI
import StrandAnalytics
import StrandDesign

// MARK: - One reading's page: its pieces

extension MetricDescriptor {
    /// The colour the reading wears on every page.
    var neoHue: NeoHue {
        switch key {
        case "hrv", "recovery": return .charge
        case "rhr", "avg_hr", "max_hr", "vitality", "vo2max", "vo2max_est", "fitness_age", "body_age": return .heart
        case "spo2": return .oxygen
        case "resp_rate": return .breath
        case "skin_temp", "stress", "energy_kcal", "active_kcal": return .warm
        default:
            switch category {
            case "Rest", "Mind": return .rest
            case "Effort": return .effort
            case "Heart": return .heart
            case "Nutrition", "Health": return .warm
            default: return .charge
            }
        }
    }

    /// True for a reading taken during sleep, so the newest one is last night's.
    var isOvernight: Bool {
        source == "my-whoop" && (category == "Rest" || ["hrv", "rhr", "resp_rate", "spo2", "skin_temp"].contains(key))
    }

    /// What the reading is, in a sentence or two. Nil where there is nothing useful to add.
    var explanation: String? {
        if let description { return description }
        switch key {
        case "avg_hr": return String(localized: "Your heart rate averaged over the whole day, sleep included.")
        case "max_hr": return String(localized: "The highest heart rate recorded that day.")
        case "energy_kcal": return String(localized: "Energy used during the day, estimated from your heart rate and profile.")
        case "active_kcal": return String(localized: "Energy used by moving, on top of what your body uses at rest.")
        case "vo2max": return String(localized: "How much oxygen your body can use at full effort. Higher usually means a fitter heart and lungs.")
        case "vo2max_est": return String(localized: "An estimate of how much oxygen your body can use at full effort, worked out on this phone. It is not a lab test.")
        case "fitness_age": return String(localized: "The age your fitness would be typical for, estimated from your resting heart rate and activity.")
        case "hrv": return String(localized: "How much the time between heartbeats varies while you sleep. It differs a lot between people, so compare it with your own usual.")
        case "rhr": return String(localized: "Your heart rate at its calmest. It often rises after hard training, alcohol, poor sleep or when you are getting ill.")
        case "resp_rate": return String(localized: "How many breaths you take a minute while you sleep. It normally changes very little from night to night.")
        case "spo2": return String(localized: "How much oxygen your blood carries while you sleep. Most healthy adults sit between 95 and 100%.")
        case "skin_temp": return String(localized: "Skin temperature at the wrist while you sleep. The room and your bedding move it too, so look for changes that last.")
        case "in_bed_min": return String(localized: "The time from going to bed to getting up, awake time included.")
        case "sleep_total_min": return String(localized: "The time you were actually asleep.")
        case "hours_vs_needed_pct": return String(localized: "The sleep you got as a share of the sleep you needed.")
        case "sleep_consistency": return String(localized: "How closely your bedtimes and wake times match from day to day.")
        case "restorative_pct": return String(localized: "The share of your sleep spent in deep and REM sleep.")
        case "restorative_min": return String(localized: "The time you spent in deep and REM sleep together.")
        case "sleep_efficiency": return String(localized: "The share of your time in bed that you were asleep.")
        case "sleep_deep_min": return String(localized: "Time in deep sleep, when the body does most of its repair. Most of it comes early in the night.")
        case "sleep_rem_min": return String(localized: "Time in REM sleep, when most dreaming happens. Most of it comes late in the night.")
        case "sleep_light_min": return String(localized: "Time in light sleep, which makes up most of a normal night.")
        case "sleep_need_min": return String(localized: "How much sleep you were estimated to need that night.")
        case "sleep_debt_min": return String(localized: "How far your sleep has fallen short of what you needed.")
        case "steps": return String(localized: "Steps counted during the day.")
        case "hr_zones13_min": return String(localized: "Time with your heart rate in the three easier zones.")
        case "hr_zones45_min": return String(localized: "Time with your heart rate in the two hardest zones.")
        case "hr_zones_all_min": return String(localized: "Time with your heart rate in any training zone.")
        case "strength_min": return String(localized: "Time spent on strength activities.")
        case "bmi": return String(localized: "Your weight compared with your height. It cannot tell muscle from fat.")
        case "mood": return String(localized: "Your own daily check-in, from 1 to 5.")
        default: return nil
        }
    }
}

/// How the newest reading sits against what is usual, in the reader's own numbers.
enum DetailUsual {
    /// The same band Health uses (`VitalBands.sigmaK`), so two pages cannot disagree.
    static func range(_ state: BaselineState?) -> ClosedRange<Double>? {
        guard let state, state.usable else { return nil }
        return (state.baseline - VitalBands.sigmaK * Baselines.sigma(state))...(state.baseline + VitalBands.sigmaK * Baselines.sigma(state))
    }

    /// Compared as printed, so a number never reads as outside a range it visibly sits in.
    static func sentence(_ value: Double, in usual: ClosedRange<Double>, ownRange: Bool, decimals: Int,
                         print: (Double) -> String) -> String {
        let scale = pow(10, Double(decimals))
        let v = (value * scale).rounded()
        let low = (usual.lowerBound * scale).rounded(), high = (usual.upperBound * scale).rounded()
        let from = print(usual.lowerBound), to = print(usual.upperBound)
        guard ownRange else {
            if v > high { return String(localized: "Above the usual adult range of \(from) to \(to).") }
            if v < low { return String(localized: "Below the usual adult range of \(from) to \(to).") }
            return String(localized: "Inside the usual adult range of \(from) to \(to).")
        }
        if v > high { return String(localized: "Above your usual range of \(from) to \(to).") }
        if v < low { return String(localized: "Below your usual range of \(from) to \(to).") }
        return String(localized: "Inside your usual range of \(from) to \(to).")
    }

    static func sentence(_ value: Double, average: Double, print: (Double) -> String) -> String {
        let shown = print(average)
        if print(value) == shown { return String(localized: "Right at your average of \(shown).") }
        return value > average ? String(localized: "Above your average of \(shown).")
            : String(localized: "Below your average of \(shown).")
    }
}

/// One day in the list of readings. Its words are made only when the row comes on screen.
struct DetailReadingRow: View {
    let reading: VitalReading
    let fraction: Double
    let hue: NeoHue
    let deviceId: String
    /// Named on the row only when the readings on the page come from more than one place.
    let namesSource: Bool
    let format: (Double) -> String

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var dateWidth: CGFloat = 104

    var body: some View {
        if let row = vitalReadingRows(readings: [reading], unit: "", strapDeviceId: deviceId, format: format).first {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                        words(row)
                        value(row)
                        bar
                    }
                } else {
                    HStack(spacing: MovaMetrics.space3) {
                        words(row).frame(width: dateWidth, alignment: .leading)
                        bar
                        value(row).frame(minWidth: 62, alignment: .trailing)
                    }
                }
            }
            .padding(.vertical, MovaMetrics.space2)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(row.time), \(row.value), \(row.source)")
        }
    }

    private var bar: some View { NeoCompareBar(fraction, color: hue.strong, track: hue.pale, height: 10) }

    private func words(_ row: VitalReadingRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.time).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.75)
            if namesSource {
                Text(row.source).font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func value(_ row: VitalReadingRow) -> some View {
        Text(row.value).font(NeoStyle.rowNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Another reading that moves with this one, or against it.
struct DetailLinkRow: View {
    let metric: MetricDescriptor
    let r: Double
    let days: Int

    var body: some View {
        let color = r >= 0 ? NeoHue.charge.strong : NeoHue.heart.strong
        HStack(spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 1) {
                Text(metric.title).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                Text("\(MetricCatalog.categoryDisplayName(metric.category)) · n = \(days)")
                    .font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NeoCompareBar(min(abs(r), 1), color: color, height: 10).frame(width: 72)
            Text("\(r >= 0 ? "+" : "−")\(String(format: "%.2f", abs(r)))")
                .font(NeoStyle.rowNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
        }
        .padding(.vertical, MovaMetrics.space2)
        .frame(minHeight: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.title), correlation \(String(format: "%.2f", r)), \(days) days")
    }
}
