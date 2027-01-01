import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Intelligence: tomorrow, the recipe, today, and every scored day

struct IntelligenceForecast: View {
    let forecast: RecoveryForecast
    let sleep: String

    private var charge: Int { Int(forecast.charge.rounded()) }
    private var band: Int { Int(forecast.band.rounded()) }
    private var low: Double { max(0, forecast.charge - forecast.band) }
    private var high: Double { min(100, forecast.charge + forecast.band) }
    private static let goose = NeoTopper.size(132)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text("Tomorrow's Charge").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: MovaMetrics.space2)
                InsightsTag(String(localized: "Estimate"), .white)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(charge)").font(NeoStyle.heroNumber)
                Text("± \(band)").font(NeoStyle.tileNumber)
            }
            .monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tomorrow's Charge estimate \(charge) plus or minus \(band)")
            scale.padding(.top, MovaMetrics.space2)
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                InsightsText(String(localized: "You'll likely wake around \(charge) ± \(band) Charge if you sleep about \(sleep) tonight.")
                             + " " + String(localized: "That would be a \(StrandPalette.recoveryState(forecast.charge).lowercased()) day."),
                             font: NeoStyle.body, color: StrandPalette.textPrimary)
                InsightsText(String(localized: "Estimate from today's effort, your typical sleep and your \(forecast.nights)-night recovery baseline, not a measurement. Your real Charge is scored from tomorrow's HRV when you wake."))
            }
            .padding(.top, MovaMetrics.space3)
        }
        .neoBlock(.charge, radius: NeoStyle.heroRadius)
    }

    private var scale: some View {
        GeometryReader { geo in
            let w = geo.size.width, goose = Self.goose
            ZStack(alignment: .topLeading) {
                Capsule().fill(NeoStyle.trackOnHue).frame(height: 30).offset(y: goose.height - 4)
                Capsule().fill(NeoHue.charge.strong)
                    .frame(width: max(30, w * (high - low) / 100), height: 30)
                    .offset(x: min(w - 30, w * low / 100), y: goose.height - 4)
                NeoTopper(mood: .steady).frame(width: goose.width, height: goose.height)
                    .offset(x: min(w - goose.width + 12, max(-12, w * forecast.charge / 100 - goose.width / 2)))
                    .allowsHitTesting(false)
                ends(w).offset(y: goose.height + 32)
            }
        }
        .frame(height: Self.goose.height + 50)
        .accessibilityHidden(true)
    }

    private func ends(_ w: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if low >= 14 { end("0", at: 14, w, strong: false) }
            end("\(Int(low.rounded()))", at: w * low / 100, w, strong: true)
            end("\(Int(high.rounded()))", at: w * high / 100, w, strong: true)
            if high <= 84 { end("100", at: w - 14, w, strong: false) }
        }
        .frame(width: w, height: 18, alignment: .topLeading)
    }

    private func end(_ text: String, at x: CGFloat, _ w: CGFloat, strong: Bool) -> some View {
        Text(text).font(StrandFont.style(.footnote, weight: strong ? .bold : .semibold)).monospacedDigit()
            .foregroundStyle(strong ? StrandPalette.textPrimary : StrandPalette.textSecondary)
            .fixedSize()
            .position(x: min(w - 14, max(14, x)), y: 9)
    }
}

/// The Charge recipe as tiles, each as big as its share. The shares are the scorer's own constants.
struct IntelligenceRecipe: View {
    let effortMax: String
    @Environment(\.dynamicTypeSize) private var textSize

    private struct Part: Identifiable {
        let name: String
        let weight: Double
        let hue: NeoHue
        var id: String { name }
        var percent: String { "\(Int((weight * 100).rounded()))%" }
    }

    private var parts: [Part] {
        [Part(name: String(localized: "HRV against your own baseline"), weight: RecoveryScorer.wHRV, hue: .charge),
         Part(name: String(localized: "Resting heart rate"), weight: RecoveryScorer.wRHR, hue: .heart),
         Part(name: String(localized: "Rest quality"), weight: RecoveryScorer.wSleep, hue: .rest),
         Part(name: String(localized: "Breathing"), weight: RecoveryScorer.wResp, hue: .breath),
         Part(name: String(localized: "Skin temp"), weight: RecoveryScorer.wSkinTemp, hue: .warm)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("What goes into Charge")
            if textSize > .xxLarge { list } else { map }
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                line(String(localized: "Effort, 0 to \(effortMax)"),
                     String(localized: "Cardiovascular load from time in heart rate zones."))
                line(String(localized: "Rest"), String(localized: "Staged from movement and heart rate."))
                InsightsRule()
                InsightsText(String(localized: "When one of these readings is missing, the others share its part."))
                InsightsText(String(localized: "Everything is computed here from the strap's raw data. It works for any day MOVA collected raw streams."))
            }
            .neoBlock()
        }
    }

    private func line(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            InsightsText(text, font: NeoStyle.body)
        }
        .accessibilityElement(children: .combine)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(parts) { InsightsMeter(title: $0.name, value: $0.percent, fraction: $0.weight, color: $0.hue.strong) }
        }
        .neoBlock()
    }

    private var map: some View {
        let p = parts, gap: CGFloat = 8
        return GeometryReader { geo in
            let left = (geo.size.width - gap) * 0.55, right = geo.size.width - gap - left
            HStack(spacing: gap) {
                tile(p[0], font: NeoStyle.heroNumber, inset: 16).frame(width: left)
                VStack(spacing: gap) {
                    tile(p[1], font: NeoStyle.blockNumber, inset: 16).frame(height: 98)
                    tile(p[2], font: NeoStyle.tileNumber, inset: 16).frame(height: 78)
                    HStack(spacing: gap) {
                        tile(p[3], font: NeoStyle.rowNumber, inset: 11)
                        tile(p[4], font: NeoStyle.rowNumber, inset: 11)
                    }
                }
                .frame(width: right)
            }
        }
        .frame(height: 268)
    }

    private func tile(_ part: Part, font: Font, inset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(part.name).font(inset > 12 ? NeoStyle.name : NeoStyle.noteStrong)
                .lineLimit(2).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Text(part.percent).font(font).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .padding(.horizontal, inset).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(part.hue.pale, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(part.name): \(part.percent) of Charge")
    }
}

/// The newest day whose Charge can be taken apart.
struct IntelligenceShaped: View {
    let day: IntelligenceEngine.Computed
    let isToday: Bool

    private var summary: String {
        guard let top = day.drivers.first, top.deltaPoints != 0 else { return "" }
        return String(localized: "\(IntelligenceWords.name(top)) made the biggest difference: \(IntelligenceWords.verdict(top)).")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle(isToday ? "What shaped today" : "What shaped your Charge",
                              note: IntelligenceWords.day(day.day, template: "EEEdMMM"))
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    NeoNumber(day.recovery.map { "\(Int($0.rounded()))" }, unit: String(localized: "Charge"),
                                font: NeoStyle.heroNumber)
                    Spacer(minLength: MovaMetrics.space2)
                    InsightsTag(IntelligenceWords.confidence(day.confidence), .white)
                }
                IntelligenceDrivers(drivers: day.drivers, verdicts: false)
                if !summary.isEmpty { InsightsText(summary, font: NeoStyle.body) }
                if let rel = day.skinTempRel {
                    InsightsText(String(localized: "Skin temperature: \(ChargeBreakdownFormat.skinTempDeviationLabel(rel)). \(ChargeBreakdownFormat.skinTempTierWord(rel.tier))."),
                                 font: NeoStyle.body)
                }
            }
            .neoBlock(.charge)
        }
    }
}

struct IntelligenceDays: View {
    let days: [IntelligenceEngine.Computed]
    @Binding var range: IntelRange
    let effortScale: EffortScale
    @State private var opened: Set<String> = []

    var body: some View {
        LazyVStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("By day", note: days.count == 1 ? String(localized: "1 day") : String(localized: "\(days.count) days"))
            TrendsPills(items: IntelRange.allCases, selection: $range) { $0.word }
            if days.isEmpty {
                InsightsText(String(localized: "No scored days in this window. Widen the range or import more history."),
                             font: NeoStyle.body)
                    .neoBlock()
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(days) { day in
                        if day.id != days.first?.id { InsightsRule() }
                        IntelligenceDayRow(day: day, effortScale: effortScale, opened: opened.contains(day.id)) {
                            withAnimation(StrandMotion.interactive) {
                                if opened.contains(day.id) { opened.remove(day.id) } else { opened.insert(day.id) }
                            }
                        }
                    }
                }
                .neoBlock()
            }
        }
    }
}

private struct IntelligenceDayRow: View {
    let day: IntelligenceEngine.Computed
    let effortScale: EffortScale
    let opened: Bool
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            if day.drivers.isEmpty {
                row
            } else {
                Button(action: toggle) { row }
                    .buttonStyle(.plain)
                    .accessibilityHint(opened ? "Hides what shaped it" : "Shows what shaped it")
            }
            if opened, !day.drivers.isEmpty {
                IntelligenceBreakdown(drivers: day.drivers, confidence: day.confidence, skinTempRel: day.skinTempRel)
                    .padding(.top, MovaMetrics.space1)
            }
        }
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: MovaMetrics.space2) { score; facts }
            } else {
                HStack(alignment: .top, spacing: 14) { score; facts }
            }
            HStack(alignment: .firstTextBaseline) {
                InsightsText(caption)
                Spacer(minLength: MovaMetrics.space2)
                if !day.drivers.isEmpty {
                    Image(systemName: opened ? "chevron.up" : "chevron.down").font(.system(.footnote, weight: .bold))
                        .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var score: some View {
        VStack(spacing: 0) {
            Text(day.recovery.map { "\(Int($0.rounded()))" } ?? "–").font(NeoStyle.tileNumber).monospacedDigit()
            Text("Charge").font(NeoStyle.noteStrong)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .foregroundStyle(day.recovery == nil ? StrandPalette.textPrimary : Color.white)
        .padding(6)
        .frame(minWidth: 68, minHeight: 68)
        .background(day.recovery.map { IntelligenceWords.hue(charge: $0).solid } ?? NeoStyle.track,
                    in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(IntelligenceWords.day(day.day)).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 4)
                Text(day.source.badge).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            }
            HStack(spacing: 4) {
                fact("Rest", day.sleepMin.map { "\(Int($0 / 60))h \(Int($0.truncatingRemainder(dividingBy: 60)))m" })
                Spacer(minLength: 0)
                fact("HRV", day.hrv.map { "\(Int($0.rounded()))" })
                Spacer(minLength: 0)
                fact("RHR", day.rhr.map { "\($0)" })
            }
            HStack(spacing: MovaMetrics.space2) {
                NeoCompareBar(min(1, max(0, (day.strain ?? 0) / 100)), color: NeoHue.effort.strong,
                                track: NeoHue.effort.pale, height: 14)
                fact("Effort", day.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) })
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ name: LocalizedStringKey, _ value: String?) -> some View {
        HStack(spacing: 4) {
            Text(name).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            Text(value ?? "–").font(NeoStyle.unit).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
        }
        .fixedSize()
    }

    private var caption: String {
        guard day.recovery != nil else { return String(localized: "No Charge for this day yet.") }
        let tier = IntelligenceWords.confidence(day.confidence)
        guard let top = day.drivers.first, top.deltaPoints != 0 else { return "\(tier)." }
        return String(localized: "\(tier). Shaped most by \(IntelligenceWords.name(top)), \(InsightsTone.signed(top.deltaPoints)).")
    }
}
