import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Charge pieces: what shaped a Charge
//
// Used by Intelligence, the Day page and the Charge sheets. Every figure is the engine's own row, shown as is.

enum IntelligenceWords {
    static func confidence(_ tier: ScoreConfidence) -> String {
        switch tier {
        case .calibrating: return String(localized: "Calibrating")
        case .building:    return String(localized: "Estimate")
        case .solid:       return String(localized: "Reliable")
        }
    }

    /// The solid that carries white text for a Charge on its three bands.
    static func hue(charge: Double) -> NeoHue { charge < 34 ? .effort : charge < 67 ? .warm : .charge }

    /// The engine's label and verdict are catalogue keys, so each is looked up before it is used in a sentence.
    static func name(_ driver: ChargeDriver) -> String { String(localized: String.LocalizationValue(driver.label)) }
    static func verdict(_ driver: ChargeDriver) -> String { String(localized: String.LocalizationValue(driver.verdict)) }

    /// "Tuesday 22 Dec" from a stored day key, or the key itself if it cannot be read.
    static func day(_ key: String, template: String = "EEEEdMMM") -> String {
        guard let date = parser.date(from: key) else { return key }
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }

    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// One row per term that fed the score: blue lifted it, orange lowered it, each bar against the biggest mover.
struct IntelligenceDrivers: View {
    let drivers: [ChargeDriver]
    var track: Color = NeoStyle.trackOnHue
    /// The plain sentence under each row. Off where the block sums them up itself.
    var verdicts = true

    var body: some View {
        let most = max(1, drivers.map { abs($0.deltaPoints) }.max() ?? 1)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(drivers.enumerated()), id: \.offset) { _, driver in
                IntelligenceDriverRow(driver: driver, most: most, track: track, verdict: verdicts)
            }
        }
    }
}

struct IntelligenceDriverRow: View {
    let driver: ChargeDriver
    let most: Int
    var track: Color = NeoStyle.trackOnHue
    var verdict = true
    @Environment(\.dynamicTypeSize) private var textSize

    private var good: Bool? { driver.deltaPoints == 0 ? nil : driver.deltaPoints > 0 }
    private var reading: String {
        driver.baselineText.isEmpty ? driver.valueText : "\(driver.valueText), \(driver.baselineText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if textSize.isAccessibilitySize {
                words
                HStack(spacing: MovaMetrics.space3) { bar; points }
            } else {
                HStack(spacing: MovaMetrics.space3) {
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    bar.frame(width: 104)
                    points.frame(minWidth: 38, alignment: .trailing)
                }
            }
            if verdict { InsightsText(IntelligenceWords.verdict(driver)) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChargeBreakdownFormat.driverAccessibilityLabel(driver))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            InsightsText(IntelligenceWords.name(driver), font: NeoStyle.name, color: StrandPalette.textPrimary)
            InsightsText(reading)
        }
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(InsightsTone.mark(good: good))
                    .frame(width: max(good == nil ? 8 : 22, geo.size.width * Double(abs(driver.deltaPoints)) / Double(most)))
            }
        }
        .frame(height: 22)
    }

    private var points: some View {
        Text(InsightsTone.signed(driver.deltaPoints)).font(NeoStyle.rowNumber).monospacedDigit()
            .foregroundStyle(StrandPalette.textPrimary)
    }
}

/// The night's skin temperature against the reader's own normal.
struct IntelligenceSkinTemp: View {
    let rel: SkinTempRelative

    var body: some View {
        let deviation = ChargeBreakdownFormat.skinTempDeviationLabel(rel)
        let tier = ChargeBreakdownFormat.skinTempTierWord(rel.tier)
        HStack(spacing: MovaMetrics.space3) {
            NeoSpot("thermometer.medium", hue: .warm, size: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text("Skin temperature").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                InsightsText("\(deviation). \(tier).")
            }
            Spacer(minLength: 0)
            InsightsTag(IntelligenceWords.confidence(.solid), .grey)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Skin temperature \(deviation). \(tier). Reliable.")
    }
}

/// The whole breakdown, for a sheet or an opened day.
struct IntelligenceBreakdown: View {
    let drivers: [ChargeDriver]
    let confidence: ScoreConfidence
    let skinTempRel: SkinTempRelative?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("What shaped it").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: MovaMetrics.space2)
                ConfidenceTierChip(confidence: confidence)
            }
            IntelligenceDrivers(drivers: drivers, track: NeoStyle.track)
            if let skinTempRel {
                InsightsRule()
                IntelligenceSkinTemp(rel: skinTempRel)
            }
        }
    }
}
