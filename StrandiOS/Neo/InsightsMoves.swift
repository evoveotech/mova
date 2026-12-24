import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA What moves you
//
// `InsightsHubViewModel` ranks the habits and fits the dose curves; this file only draws what it returns.

struct InsightsMovesPage: View {
    @ObservedObject var model: InsightsHubViewModel
    @Binding var outcome: InsightsHubViewModel.Outcome

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            TrendsPills(items: InsightsHubViewModel.Outcome.allCases, selection: $outcome) { $0.outcomeName }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Outcome metric")
            if model.ranked.isEmpty {
                InsightsNotice(title: String(localized: "Not ready yet"),
                               text: settingsText("Not enough overlap between your journal answers and \(outcome.outcomeName.lowercased()) yet. Keep logging. Each behaviour needs days both with and without it before MOVA can read its effect."),
                               symbol: "hourglass", hue: .charge)
            } else {
                InsightsPull(ranked: Array(model.ranked.prefix(4)), outcome: outcome)
                NeoSectionTitle("Every habit, ranked", note: String(localized: "Your data"))
                ranked
            }
            NeoSectionTitle("How much is too much")
            if model.doseCards.isEmpty {
                InsightsNotice(title: String(localized: "Not much logged"),
                               text: settingsText("Log alcohol or late caffeine with an amount and MOVA fits a personal dose curve: how much each extra unit tends to move your numbers. Until then it shows typical patterns, clearly labelled as not yet yours."),
                               symbol: "wineglass", hue: .effort)
            } else {
                ForEach(model.doseCards) { InsightsDoseBlock(card: $0) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("How to read this").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                InsightsText(String(localized: "Everything here is a pattern in your own logged days: an association with an effect size and confidence, never a cause or a diagnosis. Population patterns are shown as \u{201C}typical\u{201D} and are always overridden by your own data once you have enough of it. Approximations, not WHOOP\u{2019}s scores; not a medical device."))
            }
            .padding(.horizontal, MovaMetrics.space2)
            .padding(.top, 10)
        }
    }

    private var ranked: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(model.ranked.enumerated()), id: \.element.behavior) { i, row in
                if i == 0 {
                    InsightsTopMover(row: row, outcome: outcome)
                } else {
                    InsightsRule()
                    InsightsMoverRow(row: row, outcome: outcome)
                }
            }
            if !model.waiting.isEmpty {
                InsightsRule()
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.waiting.count == 1
                         ? String(localized: "\(model.waiting[0]) is not ready yet")
                         : String(localized: "Not ready yet: \(model.waiting.joined(separator: ", "))"))
                        .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    InsightsText(String(localized: "Keep logging. Each habit needs days both with and without it before MOVA can read its effect."))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .neoBlock()
    }
}

// MARK: - Words for one ranked effect

extension RankedEffect {
    /// Whether the habit went with the better direction. nil when nothing moved.
    func good(_ outcome: InsightsHubViewModel.Outcome) -> Bool? {
        effect.delta == 0 ? nil : (effect.delta > 0) == outcome.higherIsBetter
    }

    /// "14%", or the plain difference when there is no percentage to give.
    var size: String {
        if let pct = effect.pctChange { return "\(Int(abs(pct).rounded()))%" }
        return String(format: "%.1f", abs(effect.delta))
    }

    var change: String {
        effect.delta > 0 ? String(localized: "\(size) higher")
            : effect.delta < 0 ? String(localized: "\(size) lower") : String(localized: "No different")
    }

    var lagWords: String {
        switch lag {
        case 0:  return String(localized: "Same day")
        case 1:  return String(localized: "Next morning")
        default: return String(localized: "\(lag) mornings later")
        }
    }

    var effectWords: String {
        String(localized: "\(InsightsHubView.effectMagnitudeWord(effect.cohensD).capitalized) effect, d \(String(format: "%.2f", abs(effect.cohensD)))")
    }

    /// Whole sentences only, so nothing has to be stitched together in another language.
    var plainSentence: String {
        let what: String
        if effect.delta > 0 {
            what = String(localized: "On days you logged \(behavior), \(outcome) was \(size) higher.")
        } else if effect.delta < 0 {
            what = String(localized: "On days you logged \(behavior), \(outcome) was \(size) lower.")
        } else {
            what = String(localized: "On days you logged \(behavior), \(outcome) was no different.")
        }
        let when: String
        switch lag {
        case 0:  when = String(localized: "It shows up the same day.")
        case 1:  when = String(localized: "It shows up the next morning.")
        default: when = String(localized: "It shows up \(lag) mornings later.")
        }
        return what + " " + when
    }
}

private extension ScoreConfidence {
    var insightsWord: String {
        switch self {
        case .solid:       return String(localized: "Solid")
        case .building:    return String(localized: "Building")
        case .calibrating: return String(localized: "Calibrating")
        }
    }
}

// MARK: - The pull: left lowers it, right raises it

private struct InsightsPull: View {
    let ranked: [RankedEffect]
    let outcome: InsightsHubViewModel.Outcome

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            if let first = ranked.first {
                Text("\(first.behavior) moves your \(outcome.outcomeName) the most")
                    .font(NeoStyle.headline).foregroundStyle(NeoStyle.onScene)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack {
                Text("Lowers it")
                Spacer()
                Text("Raises it")
            }
            .font(NeoStyle.button).foregroundStyle(NeoStyle.onScene)
            VStack(spacing: MovaMetrics.space2) {
                ForEach(Array(ranked.enumerated()), id: \.element.behavior) { i, row in
                    line(row, strongest: i == 0)
                }
            }
            .background { Capsule().fill(NeoStyle.trackOnHue).frame(width: 4) }
            if !outcome.higherIsBetter {
                InsightsText(String(localized: "Lower is usually the better way for this one, so lowering it is drawn in blue."),
                             color: NeoStyle.onSceneSoft)
            }
        }
        .padding(NeoStyle.blockPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoStyle.scene(.steady).sky,
                    in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        // The block is a picture, the same by day and by night, so its marks keep their light colours.
        .environment(\.colorScheme, .light)
    }

    private func weight(_ row: RankedEffect) -> Double { abs(row.effect.pctChange ?? row.effect.delta) }

    private func line(_ row: RankedEffect, strongest: Bool) -> some View {
        let raises = row.effect.delta > 0
        let share = weight(row) / max(ranked.map(weight).max() ?? 1, 0.0001)
        let hue = InsightsTone.hue(good: row.good(outcome))
        return HStack(spacing: 14) {
            if raises { name(row).frame(maxWidth: .infinity, alignment: .trailing) }
            GeometryReader { geo in
                Text(row.size).font(NeoStyle.rowNumber).monospacedDigit()
                    .foregroundStyle(strongest ? Color.white : NeoStyle.onScene)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: max(58, geo.size.width * share), height: 46)
                    .background(strongest ? hue.solid : hue.mid,
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .frame(maxWidth: .infinity, alignment: raises ? .leading : .trailing)
            }
            .frame(height: 46)
            if !raises { name(row).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.behavior): \(row.change)")
    }

    private func name(_ row: RankedEffect) -> some View {
        Text(row.behavior).font(NeoStyle.name).foregroundStyle(NeoStyle.onScene)
            .lineLimit(2).minimumScaleFactor(0.7)
    }
}

// MARK: - The ranked list

private struct InsightsTopMover: View {
    let row: RankedEffect
    let outcome: InsightsHubViewModel.Outcome

    var body: some View {
        let e = row.effect
        // A share of 100 for the two scores; against the larger group for HRV and resting heart rate.
        let full = outcome == .recovery || outcome == .sleep ? 100 : max(e.meanWith, e.meanWithout, 1) * 1.1
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center) {
                    Text(row.behavior).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: MovaMetrics.space2)
                    InsightsTag(row.confidence.insightsWord, row.confidence == .solid ? .dark : .grey)
                }
                InsightsText(row.plainSentence, font: NeoStyle.body)
            }
            InsightsMeter(title: String(localized: "With, \(e.nWith) days"), value: outcome.format(e.meanWith),
                          fraction: e.meanWith / full, color: InsightsTone.mark(good: row.good(outcome)))
            InsightsMeter(title: String(localized: "Without, \(e.nWithout) days"), value: outcome.format(e.meanWithout),
                          fraction: e.meanWithout / full, color: NeoHue.plain.mid)
            CustomiseFlow {
                InsightsTag(row.lagWords)
                InsightsTag(row.effectWords)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct InsightsMoverRow: View {
    let row: RankedEffect
    let outcome: InsightsHubViewModel.Outcome

    var body: some View {
        let e = row.effect
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(row.behavior).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: MovaMetrics.space2)
                InsightsTag(row.confidence.insightsWord)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    means(e)
                    Spacer(minLength: 0)
                    change
                }
                VStack(alignment: .leading, spacing: 2) { means(e); change }
            }
            InsightsText(String(localized: "\(row.lagWords). \(e.nWith) days with, \(e.nWithout) without. \(row.effectWords)."))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func means(_ e: BehaviorEffect) -> some View {
        mean(outcome.format(e.meanWith), String(localized: "with"))
        mean(outcome.format(e.meanWithout), String(localized: "without"))
    }

    private func mean(_ value: String, _ word: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(NeoStyle.factNumber).monospacedDigit()
            Text(word).font(NeoStyle.unit)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .lineLimit(1)
    }

    private var change: some View {
        HStack(spacing: 6) {
            Circle().fill(InsightsTone.mark(good: row.good(outcome))).frame(width: 12, height: 12)
            Text(row.change).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
        }
    }
}

// MARK: - How much is too much

/// The personal curve as steps from a zero line, one per dose, with the dose picker under them.
private struct InsightsDoseBlock: View {
    let card: InsightsHubViewModel.DoseCard
    /// One above the first, so the page opens on a second drink.
    @State private var dose = 2

    private var hue: NeoHue { card.behavior == .alcohol ? .effort : .warm }

    var body: some View {
        let r = card.response
        // The change against one dose, on the latest value: "where you'd likely land".
        let delta = r.delta(fromDose: 1, toDose: dose)
        let projected = card.latestOutcome.map { max(0, min(card.outcomeCeiling, $0 + delta)) }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space3) {
                InsightsDisc(symbol: card.symbol)
                Text(card.title).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                InsightsTag(r.confidence.insightsWord, r.confidence == .solid ? .dark : .white)
            }
            InsightsText(sentence(r), font: NeoStyle.body)
            if r.priorDominated {
                InsightsText(String(localized: "Based mostly on typical patterns, not yet yours. Log a few more \(card.unitLabel.lowercased()) days and this becomes yours."), font: NeoStyle.body)
            }
            steps(r)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(card.forecastOverline), \(doseWords)").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                InsightsText(forecast(delta), font: NeoStyle.body)
            }
            .accessibilityElement(children: .combine)
            InsightsRow(spacing: 10) {
                NeoFact(card.behavior == .alcohol ? "Per extra drink" : "Each step later",
                          value: signed(r.perUnit),
                          unit: r.priorDominated ? String(localized: "typical") : String(localized: "your data"))
                    .frame(maxWidth: .infinity)
                NeoFact("Tomorrow\u{2019}s \(card.outcomeName)",
                          value: projected.map { "\(Int($0.rounded()))\(card.outcomeSuffix)" })
                    .frame(maxWidth: .infinity)
            }
            if projected == nil {
                InsightsText(String(localized: "Tomorrow\u{2019}s \(card.outcomeName) needs a recent day to start from."))
            }
            if card.timingProxy {
                InsightsText(String(localized: "Dose here is timing (later in the day is stronger), not milligrams."))
            }
        }
        .neoBlock(hue)
    }

    private func steps(_ r: DoseResponse) -> some View {
        let top = r.curve.map { abs($0.outcomeDelta) }.max() ?? 0
        let falls = r.perUnit <= 0
        return VStack(alignment: .leading, spacing: 6) {
            InsightsText(card.behavior == .alcohol ? String(localized: "Compared with none at all")
                                                   : String(localized: "Compared with caffeine in the morning"))
            if falls { zeroLine }
            HStack(alignment: falls ? .top : .bottom, spacing: MovaMetrics.space2) {
                ForEach(r.curve, id: \.dose) { step(point: $0, top: top, falls: falls) }
            }
            .frame(height: 114, alignment: falls ? .top : .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(curveWords(r))
            if !falls { zeroLine }
            HStack(spacing: MovaMetrics.space2) {
                ForEach(card.doseChoices, id: \.self) { choice in
                    InsightsChip(title: choiceWord(choice), chosen: choice == dose) { dose = choice }
                }
            }
            .padding(.top, 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Preview dose")
        }
    }

    private var zeroLine: some View { Capsule().fill(NeoStyle.trackOnHue).frame(height: 6) }

    private func step(point: DoseCurvePoint, top: Double, falls: Bool) -> some View {
        let flat = point.outcomeDelta == 0 || top == 0
        let on = point.dose == dose
        return Text(flat ? "0" : signed(point.outcomeDelta))
            .font(NeoStyle.name).monospacedDigit()
            .foregroundStyle(on && !flat ? Color.white : StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.vertical, 7).padding(.horizontal, 3)
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(height: flat ? 34 : 38 + abs(point.outcomeDelta) / top * 74, alignment: falls ? .bottom : .top)
            .background(flat ? NeoStyle.trackOnHue : on ? hue.solid : hue.mid,
                        in: RoundedRectangle(cornerRadius: flat ? 17 : 18, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { dose = point.dose }
    }

    // MARK: Words

    private func choiceWord(_ d: Int) -> String {
        guard card.behavior == .caffeine else { return card.doseChoiceLabel(d) }
        switch d {
        case 0:  return String(localized: "Morning")
        case 1:  return String(localized: "Noon")
        case 2:  return String(localized: "2 pm on")
        default: return String(localized: "Evening")
        }
    }

    private var doseWords: String {
        card.behavior == .caffeine ? choiceWord(dose).lowercased()
            : dose == 1 ? String(localized: "1 drink") : card.stepLabel(dose)
    }

    private func sentence(_ r: DoseResponse) -> String {
        let size = amount(r.perUnit), lower = r.perUnit <= 0, n = r.nUser, name = card.outcomeName
        if r.contradictsPrior && !r.priorDominated {
            return String(localized: "In your data so far, this doesn\u{2019}t move your \(name) the way it typically does, from \(n) days.")
        }
        switch (card.behavior, r.priorDominated) {
        case (.alcohol, true):
            return lower ? String(localized: "Each extra drink typically lines up with about \(size) lower \(name). You have \(n) drink days so far.")
                         : String(localized: "Each extra drink typically lines up with about \(size) higher \(name). You have \(n) drink days so far.")
        case (.alcohol, false):
            return lower ? String(localized: "Each extra drink tends to line up with about \(size) lower \(name) for you, from \(n) drink days.")
                         : String(localized: "Each extra drink tends to line up with about \(size) higher \(name) for you, from \(n) drink days.")
        case (.caffeine, true):
            return lower ? String(localized: "Each step later in the day typically lines up with about \(size) lower \(name). You have \(n) caffeine days so far.")
                         : String(localized: "Each step later in the day typically lines up with about \(size) higher \(name). You have \(n) caffeine days so far.")
        case (.caffeine, false):
            return lower ? String(localized: "Each step later in the day tends to line up with about \(size) lower \(name) for you, from \(n) caffeine days.")
                         : String(localized: "Each step later in the day tends to line up with about \(size) higher \(name) for you, from \(n) caffeine days.")
        }
    }

    private func forecast(_ delta: Double) -> String {
        let name = card.outcomeName
        guard dose > 1 else {
            return String(localized: "No extra tonight. Your \(name) forecast stays where it is.")
        }
        // The comparison is named because the bars above are measured against none, not against one.
        let size = "\(Int(abs(delta).rounded()))\(card.outcomeSuffix)", lower = delta <= 0
        let what: String
        if card.behavior == .alcohol {
            what = lower ? String(localized: "Compared with one drink, \(card.stepLabel(dose)) tonight tend to line up with about \(size) lower \(name) tomorrow.")
                         : String(localized: "Compared with one drink, \(card.stepLabel(dose)) tonight tend to line up with about \(size) higher \(name) tomorrow.")
        } else {
            what = lower ? String(localized: "Compared with noon, caffeine this late tends to line up with about \(size) lower \(name) tomorrow.")
                         : String(localized: "Compared with noon, caffeine this late tends to line up with about \(size) higher \(name) tomorrow.")
        }
        let basis = card.response.priorDominated
            ? String(localized: "Based on typical patterns.")
            : String(localized: "Based on \(card.response.nUser) of your own days.")
        return what + " " + basis
    }

    private func curveWords(_ r: DoseResponse) -> String {
        r.priorDominated
            ? String(localized: "Dose-response curve. Each extra \(card.unitNoun) lines up with about \(signed(r.perUnit)) on \(card.outcomeName), typical patterns.")
            : String(localized: "Dose-response curve. Each extra \(card.unitNoun) lines up with about \(signed(r.perUnit)) on \(card.outcomeName), your own data.")
    }

    private func amount(_ v: Double) -> String {
        let rounded = (abs(v) * 10).rounded() / 10
        let body = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return body + card.outcomeSuffix
    }

    private func signed(_ v: Double) -> String { (v < 0 ? "\u{2212}" : v > 0 ? "+" : "") + amount(v) }
}
