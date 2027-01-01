import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Insights: what it shows
//
// `InsightsView` loads the journal, runs the comparisons and owns the experiment; this file draws them.

/// Everything about a running experiment that the page shows, already worked out and formatted.
struct InsightsExperiment {
    enum Day { case kept, missed, today, ahead }

    let habit: String
    let question: String
    let started: String
    let days: [Day]
    let without: (value: String, fraction: Double, days: Int)
    let with: (value: String, fraction: Double, days: Int)
    let reading: String
    let change: String?
    let kept: Int
    let signal: String
    let loggedToday: Bool
}

struct InsightsMovesLink: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                InsightsDisc(symbol: "wand.and.sparkles")
                VStack(alignment: .leading, spacing: 1) {
                    Text("What moves you").font(NeoStyle.name).foregroundStyle(NeoStyle.onScene)
                    InsightsText(String(localized: "Your habits ranked by how much they move your Charge, plus your alcohol and caffeine curves."),
                                 color: NeoStyle.onSceneSoft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(.subheadline, weight: .bold))
                    .foregroundStyle(NeoStyle.onScene).accessibilityHidden(true)
            }
            .padding(NeoStyle.blockPadding)
            .background(NeoStyle.scene(.steady).sky,
                        in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
            .environment(\.colorScheme, .light)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("What moves you. Ranked patterns in your own data, and your dose-response.")
    }
}

// MARK: - Experiment

struct InsightsExperimentBlock: View {
    let plan: InsightsExperiment
    let done: () -> Void
    let skip: () -> Void
    let end: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: plan.habit).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                InsightsText(plan.question, font: NeoStyle.bodyStrong, color: StrandPalette.textPrimary)
                InsightsText(String(localized: "Started \(plan.started). Kept only on this phone."), font: NeoStyle.body)
            }
            days
            InsightsMeter(title: String(localized: "Without it, \(plan.without.days) days"), value: plan.without.value,
                          fraction: plan.without.fraction, color: NeoHue.oxygen.mid, track: NeoStyle.trackOnHue)
            InsightsMeter(title: String(localized: "With it, \(plan.with.days) days"), value: plan.with.value,
                          fraction: plan.with.fraction, color: NeoHue.oxygen.strong, track: NeoStyle.trackOnHue)
            InsightsText(plan.reading, font: NeoStyle.body)
            InsightsRow {
                Group {
                    NeoFact("Change", value: plan.change)
                    NeoFact("Kept up", value: "\(plan.kept)%")
                    NeoFact("Signal", value: plan.signal)
                }
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: MovaMetrics.space2) {
                Button("Mark done today", action: done)
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(plan.loggedToday)
                if plan.loggedToday { InsightsText(String(localized: "Logged today.")) }
                SettingsButtons {
                    Button("Skip today", action: skip)
                    Button("End", action: end)
                        .accessibilityHint("End the experiment plan. Journal and metric history stay untouched.")
                }
                .buttonStyle(SettingsButtonStyle(tone: .white))
            }
        }
        .neoBlock(.oxygen)
    }

    private var days: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: MovaMetrics.space2) {
            ForEach(Array(plan.days.enumerated()), id: \.offset) { i, day in
                Group {
                    if day == .kept {
                        Image(systemName: "checkmark").font(.system(.subheadline, weight: .bold))
                    } else {
                        Text("\(i + 1)").font(NeoStyle.button).monospacedDigit().minimumScaleFactor(0.5)
                    }
                }
                .foregroundStyle(day == .kept ? Color.white : day == .today ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                .frame(width: 38, height: 38)
                .background(fill(day), in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Experiment progress")
        .accessibilityValue("\(plan.days.filter { $0 != .ahead }.count) of \(plan.days.count) days, \(plan.days.filter { $0 == .kept }.count) kept")
    }

    private func fill(_ day: InsightsExperiment.Day) -> Color {
        switch day {
        case .kept:   return NeoHue.oxygen.solid
        case .missed: return NeoHue.oxygen.mid
        case .today:  return StrandPalette.textPrimary
        case .ahead:  return NeoStyle.trackOnHue
        }
    }
}

/// Setting up the next experiment: one habit, one outcome, one window.
struct InsightsExperimentSetup: View {
    let habits: [String]
    @Binding var habit: String
    let outcomes: [(id: String, name: String)]
    @Binding var outcome: String
    let lengths: [Int]
    @Binding var length: Int
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Run a clean personal test").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                InsightsText(String(localized: "Pick one habit, one outcome and a short window. MOVA compares days with it against your days without it before the start. Kept only on this phone."))
            }
            if habits.isEmpty {
                InsightsText(String(localized: "Log at least one habit before starting an experiment."),
                             font: NeoStyle.bodyStrong, color: StrandPalette.textPrimary)
                    .padding(.top, 4)
            } else {
                Menu {
                    Picker("Habit", selection: $habit) {
                        ForEach(habits, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack {
                        Text(verbatim: habit).font(NeoStyle.name).multilineTextAlignment(.leading)
                        Spacer(minLength: MovaMetrics.space2)
                        Image(systemName: "chevron.down").font(NeoStyle.noteStrong)
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, MovaMetrics.space4)
                    .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                    .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Experiment behaviour")
                .accessibilityValue(habit)
                .padding(.top, 4)
                InsightsRow(spacing: 6) {
                    ForEach(outcomes, id: \.id) { item in
                        InsightsChip(title: item.name, chosen: item.id == outcome, fill: NeoStyle.track) { outcome = item.id }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Experiment outcome metric")
                InsightsRow(spacing: 6) {
                    ForEach(lengths, id: \.self) { days in
                        InsightsChip(title: String(localized: "\(days) days"), chosen: days == length, fill: NeoStyle.track) { length = days }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Experiment window length")
                Button("Start experiment", action: start)
                    .buttonStyle(SettingsButtonStyle())
                    .padding(.top, 4)
            }
        }
        .neoBlock()
    }
}

// MARK: - With and without

struct InsightsEffects: View {
    let effects: [BehaviorEffect]
    let higherIsBetter: Bool
    /// True for the two scores, which are drawn out of 100.
    let outOfHundred: Bool
    let format: (Double) -> String

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(Array(effects.enumerated()), id: \.element.behavior) { i, e in
                if i > 0 { InsightsRule() }
                row(e, first: i == 0)
            }
        }
        .neoBlock()
    }

    private func row(_ e: BehaviorEffect, first: Bool) -> some View {
        let good: Bool? = e.delta == 0 ? nil : (e.delta > 0) == higherIsBetter
        let full = outOfHundred ? 100 : max(e.meanWith, e.meanWithout, 1) * 1.1
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(verbatim: e.behavior).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: MovaMetrics.space2)
                InsightsTag(e.significant ? String(localized: "Significant") : String(localized: "Exploratory"),
                            e.significant ? .dark : .grey)
            }
            VStack(spacing: 5) {
                bar(e.meanWith / full, InsightsTone.mark(good: good), format(e.meanWith))
                bar(e.meanWithout / full, NeoHue.plain.mid, format(e.meanWithout))
            }
            InsightsText((first ? String(localized: "Top bar with, bottom bar without.") + " " : "") + words(e))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(e))
    }

    private func bar(_ fraction: Double, _ color: Color, _ value: String) -> some View {
        HStack(spacing: 10) {
            NeoCompareBar(fraction, color: color, track: .clear, height: 20)
            Text(value).font(NeoStyle.rowNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 62, alignment: .trailing)
        }
    }

    private func words(_ e: BehaviorEffect) -> String {
        let size = e.pctChange.map { "\(Int(abs($0).rounded()))%" } ?? String(format: "%.1f", abs(e.delta))
        let effect = String(localized: "\(InsightsHubView.effectMagnitudeWord(e.cohensD).capitalized) effect, d \(String(format: "%.2f", abs(e.cohensD))).")
        let what = e.delta > 0 ? String(localized: "\(size) higher across \(e.nWith) and \(e.nWithout) days.")
            : e.delta < 0 ? String(localized: "\(size) lower across \(e.nWith) and \(e.nWithout) days.")
            : String(localized: "No different across \(e.nWith) and \(e.nWithout) days.")
        return what + " " + effect
    }

    private func spoken(_ e: BehaviorEffect) -> String {
        let sentence = BehaviorInsights.sentence(e), d = String(format: "%.2f", e.cohensD)
        return e.significant
            ? String(localized: "\(sentence) Cohen's d \(d). Statistically significant.")
            : String(localized: "\(sentence) Cohen's d \(d). Exploratory, not yet significant.")
    }
}

// MARK: - Activity costs

struct InsightsCosts: View {
    let costs: [ActivityCost]
    let symbol: (String) -> String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let one = textSize.isAccessibilitySize
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: one ? 1 : 2),
                  spacing: 10) {
            ForEach(costs, id: \.sport) { tile($0) }
        }
    }

    private func tile(_ cost: ActivityCost) -> some View {
        let hue = WorkoutLook.hue(cost.sport), points = Int(abs(cost.delta).rounded())
        // A positive cost means the next morning sat below the untouched days.
        let shown = points == 0 ? "0" : cost.delta >= 0 ? "\u{2212}\(points)" : "+\(points)"
        return VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(spacing: MovaMetrics.space2) {
                Image(systemName: symbol(cost.sport)).font(.system(.title3, weight: .semibold))
                    .foregroundStyle(hue.strong).accessibilityHidden(true)
                Text(verbatim: cost.sport).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            VStack(alignment: .leading, spacing: 0) {
                NeoNumber(shown, unit: String(localized: "Charge"), font: NeoStyle.blockNumber)
                InsightsText(String(localized: "the next morning"))
            }
            VStack(spacing: 3) {
                fact("Next morning", "\(Int(cost.meanNextMorning.rounded()))")
                fact("Rest baseline", "\(Int(cost.baselineMean.rounded()))")
                fact("Bounce back", cost.daysToBaseline.map { $0 == 1 ? String(localized: "1 day") : String(localized: "\($0) days") }
                     ?? String(localized: "Over 7 days"))
                fact("Sessions", "\(cost.n)")
            }
            InsightsTag(cost.confidence == .solid ? String(localized: "Solid") : String(localized: "Building"), .white)
        }
        .neoBlock(hue, radius: NeoStyle.readingRadius, padding: 14)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(cost.sentence()))
    }

    private func fact(_ name: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(name).foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: 2)
            Text(value).fontWeight(.bold).foregroundStyle(StrandPalette.textPrimary)
        }
        .font(NeoStyle.caption)
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

// MARK: - Readings that move together

struct InsightsLink: Identifiable {
    let id: String
    let title: String
    let blurb: String
    let r: Double
    let n: Int
    let clear: Bool
}

struct InsightsLinks: View {
    let links: [InsightsLink]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(links.enumerated()), id: \.element.id) { i, link in
                if i > 0 { InsightsRule() }
                row(link)
            }
        }
        .neoBlock()
    }

    private func row(_ link: InsightsLink) -> some View {
        let value = (link.r > 0 ? "+" : link.r < 0 ? "\u{2212}" : "") + String(format: "%.2f", abs(link.r))
        let sure = link.clear ? String(localized: "From \(link.n) days, unlikely to be chance.")
                              : String(localized: "From \(link.n) days, not significant.")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(link.title).font(NeoStyle.cardTitle).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: MovaMetrics.space2)
                Text(value).font(NeoStyle.rowNumber).monospacedDigit()
            }
            .foregroundStyle(StrandPalette.textPrimary)
            InsightsPullBar(r: link.r)
            (Text(strength(link.r)).fontWeight(.bold).foregroundColor(StrandPalette.textPrimary)
                + Text(" \(link.blurb) \(sure)").foregroundColor(StrandPalette.textSecondary))
                .font(NeoStyle.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func strength(_ r: Double) -> String {
        let up = r > 0
        switch abs(r) {
        case ..<0.1: return String(localized: "No clear link.")
        case ..<0.3: return up ? String(localized: "A weak positive link.") : String(localized: "A weak negative link.")
        case ..<0.5: return up ? String(localized: "A moderate positive link.") : String(localized: "A moderate negative link.")
        case ..<0.7: return up ? String(localized: "A strong positive link.") : String(localized: "A strong negative link.")
        default:     return up ? String(localized: "A very strong positive link.") : String(localized: "A very strong negative link.")
        }
    }
}

/// Zero in the middle, filled left or right by the strength of the link.
struct InsightsPullBar: View {
    let r: Double

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2, w = min(1, abs(r)) * half
            ZStack(alignment: .leading) {
                Capsule().fill(NeoStyle.track).frame(height: 20)
                Capsule().fill(r >= 0 ? NeoHue.charge.strong : NeoHue.effort.strong)
                    .frame(width: w, height: 20).offset(x: r >= 0 ? half : half - w)
                Capsule().fill(StrandPalette.textPrimary).frame(width: 4, height: 24).offset(x: half - 2)
            }
        }
        .frame(height: 24)
        .accessibilityHidden(true)
    }
}
