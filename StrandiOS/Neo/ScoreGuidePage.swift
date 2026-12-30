import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - How your scores work
//
// Each picture is drawn from the scorer's own weights, so it cannot promise a mix the app does not use.

struct ScoreGuidePage: View {
    let initialSection: ScoreSection?
    let onClose: () -> Void

    @State private var highlighted: ScoreSection?
    @AppStorage(PuffinFlags.banisterEffortKey) private var usesBanister = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    header
                    intro
                    charge
                    effort
                    rest
                    confidence
                    honesty
                    Button(action: onClose) {
                        Text("Got it").frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(NeoButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, MovaMetrics.screenHPadding)
                .padding(.vertical, MovaMetrics.space6)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { jump(using: proxy) }
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .movaSheetPresentation(largeFirst: true)
    }

    // MARK: Top

    private var header: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            Text("How your scores work").font(NeoStyle.screenTitle).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            NeoIconButton(symbol: "xmark", label: "Close", action: onClose)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Three scores a day, each from 0 to 100, worked out on \(Platform.deviceNounPhrase).")
                .font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
            Text("The big numbers below are examples.").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, MovaMetrics.space1)
    }

    // MARK: Charge

    private var charge: some View {
        block(.charge, hue: .charge, question: "How recovered are you?") {
            let inputs = ScoreGuideWeights.charge
            let most = inputs.map(\.weight).max() ?? 1
            VStack(alignment: .leading, spacing: 9) {
                ForEach(inputs) { input in
                    ScoreGuideShare(input: input, fraction: input.weight / most,
                                    color: input.weight == most ? NeoHue.charge.strong : NeoHue.charge.mid)
                }
            }
            words("Led by your heart rate variability (HRV) against your own baseline. Higher HRV than your baseline means more Charge. Skin temperature is an early flag for illness or overdoing it. If a reading is missing, the others count for more.")
            words("MOVA needs a few nights to learn your baseline first. Until then you will see Calibrating.")
            nextToWhoop("Same core idea as WHOOP's Recovery % (HRV-led recovery), but our weighting and baseline maths are our own, and openly documented.")
        }
    }

    // MARK: Effort

    private var effort: some View {
        block(.effort, hue: .effort, question: "How hard did your heart work?") {
            if usesBanister {
                words("You turned on the exponential intensity scale in Settings, so MOVA uses a smooth curve that climbs steeply as you work harder, not five zones.")
            } else {
                ScoreGuideZones()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(usesBanister ? "Harder effort counts for more" : "Harder zones count for more").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                words("Your heart rate through the day adds up, measured against your own resting and maximum heart rate. The scale is logarithmic, so easy days sit low, and an all-out day gets near 100, which stays genuinely rare.")
                // The older copy said steps and active energy lift a quiet day. The scorer reads heart rate only.
                if !usesBanister {
                    words("Time below the easy zone adds nothing, so a gentle walk can leave Effort low.")
                }
            }
            nextToWhoop("Same cardiovascular-load idea as WHOOP's Day Strain, on a longer ruler, so all three scores share one scale. The rungs didn't move, so a 100 is as rare as a 21.0 was.") {
                VStack(spacing: 6) {
                    ruler("WHOOP", top: "21", fill: NeoHue.plain.mid, ink: StrandPalette.textPrimary)
                    ruler("MOVA", top: "100", fill: NeoHue.effort.solid, ink: .white)
                }
                .padding(.top, MovaMetrics.space2)
            }
        }
    }

    private func ruler(_ name: String, top: String, fill: Color, ink: Color) -> some View {
        HStack {
            Text(verbatim: "0")
            Spacer()
            Text(verbatim: name)
            Spacer()
            Text(verbatim: top)
        }
        .font(.system(.footnote, weight: .semibold)).foregroundStyle(ink)
        .padding(.horizontal, 14)
        .frame(minHeight: 30)
        .background(fill, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): 0 to \(top)")
    }

    // MARK: Rest

    private var rest: some View {
        block(.rest, hue: .rest, question: "How restorative was your sleep?") {
            let parts = ScoreGuideWeights.rest
            let colors = [NeoHue.rest.solid, NeoHills.Stage.light.color, NeoHue.rest.mid, NeoStyle.trackOnHue]
            ScoreGuideParts(parts: parts, colors: colors)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { i, part in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(colors[i]).frame(width: 11, height: 11)
                        Text(verbatim: part.name).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityHidden(true)
            words("How long you slept, against how much you personally need, is the biggest part.")
            nextToWhoop("Similar in spirit to WHOOP's Sleep Performance %. Our mix is our own.")
        }
    }

    // MARK: How sure

    @ViewBuilder private var confidence: some View {
        NeoSectionTitle("How sure is MOVA?")
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: MovaMetrics.space2))
        layout {
            sure("Calibrating", "Still learning your baseline, or not enough data yet.", level: 1, color: NeoHue.plain.mid)
            sure("Building", "Enough to show, but it's thin.", level: 2, color: NeoHue.warm.mid)
            sure("Solid", "Everything it needs is there.", level: 3, color: NeoHue.charge.strong)
        }
        .fixedSize(horizontal: false, vertical: true)
        Text("Every score carries one of these labels. When MOVA can't compute a score honestly, it shows nothing rather than a fake number.")
            .font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .neoBlock(.warm)
    }

    private func sure(_ title: LocalizedStringKey, _ meaning: LocalizedStringKey, level: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                ForEach(1...3, id: \.self) { i in
                    Capsule().fill(i <= level ? color : NeoStyle.track).frame(height: 14)
                }
            }
            .padding(.bottom, 7)
            .accessibilityHidden(true)
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(meaning).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, MovaMetrics.space3)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var honesty: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            words("These are NOT WHOOP's scores: we don't have WHOOP's private algorithms and don't pretend to. They're built from your strap's raw signals using published, peer-reviewed sport science, and computed entirely on your device. They aim at the same three questions using open science, so they'll usually track WHOOP's in direction, but won't match number for number. And that's the point.")
            Text("These are independent approximations from a consumer strap, built on open science: not medical advice, and not WHOOP's official scores.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock()
    }

    // MARK: Pieces

    private func block<Content: View>(_ section: ScoreSection, hue: NeoHue, question: LocalizedStringKey,
                                      @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous)
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(section.displayName).font(.system(.callout, weight: .bold))
                    Text(question).font(NeoStyle.sectionTitle)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                Text(verbatim: section.sampleNumber).font(.system(size: 76, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).fixedSize()
                    .padding(.vertical, -10)
                    .accessibilityLabel("Example score: \(section.sampleNumber)")
            }
            .foregroundStyle(Color.white)
            .padding(NeoStyle.blockPadding)
            .background(hue.solid)
            VStack(alignment: .leading, spacing: MovaMetrics.space3) { content() }
                .padding(NeoStyle.blockPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hue.pale)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(StrandPalette.textPrimary, lineWidth: 3).opacity(highlighted == section ? 1 : 0))
        .animation(.easeOut(duration: 0.35), value: highlighted)
        .id(section.id)
    }

    private func words(_ text: LocalizedStringKey) -> some View {
        Text(text).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func nextToWhoop(_ text: LocalizedStringKey) -> some View { nextToWhoop(text) { EmptyView() } }

    private func nextToWhoop<Extra: View>(_ text: LocalizedStringKey, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Next to WHOOP").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            Text(text).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            extra()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, MovaMetrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoStyle.trackOnHue, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
    }

    /// Opens at the score the reader tapped and outlines it for a moment.
    private func jump(using proxy: ScrollViewProxy) {
        guard let section = initialSection else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(section.id, anchor: .top) }
            highlighted = section
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if highlighted == section { highlighted = nil }
            }
        }
    }
}

// MARK: - What counts, and how much

enum ScoreGuideWeights {
    struct Part: Identifiable {
        let name: String
        let weight: Double
        var id: String { name }
        var spoken: String { String(localized: "\(name) \(Int((weight * 100).rounded())) percent") }
    }

    /// The five inputs the app feeds the scorer.
    static var charge: [Part] {
        [Part(name: String(localized: "HRV"), weight: RecoveryScorer.wHRV),
         Part(name: String(localized: "Resting HR"), weight: RecoveryScorer.wRHR),
         Part(name: String(localized: "Last night's Rest"), weight: RecoveryScorer.wSleep),
         Part(name: String(localized: "Breathing rate"), weight: RecoveryScorer.wResp),
         Part(name: String(localized: "Skin temperature"), weight: RecoveryScorer.wSkinTemp)]
    }

    static var rest: [Part] {
        [Part(name: String(localized: "How long, against your need"), weight: AnalyticsEngine.Rest.wDuration),
         Part(name: String(localized: "Asleep against in bed"), weight: AnalyticsEngine.Rest.wEfficiency),
         Part(name: String(localized: "Deep and REM"), weight: AnalyticsEngine.Rest.wRestorative),
         Part(name: String(localized: "Steady sleep and wake times"), weight: AnalyticsEngine.Rest.wConsistency)]
    }

    /// A copy of the weights in `StrainScorer.edwardsZones` (StrandAnalytics/StrainScorer.swift), which is
    /// not public. A minute in the top zone counts five times a minute in the first. Keep the two the same.
    static let effortZoneWeightsCopiedFromStrainScorer = [1, 2, 3, 4, 5]
}

/// One input's name and a bar as long as its share of the biggest one.
private struct ScoreGuideShare: View {
    let input: ScoreGuideWeights.Part
    let fraction: Double
    let color: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(verbatim: input.name).font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: typeSize.isAccessibilitySize ? nil : 124, alignment: .leading)
            NeoCompareBar(fraction, color: color, track: .clear)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(input.spoken)
    }
}

/// Five steps, each as tall as what a minute in that zone counts for.
private struct ScoreGuideZones: View {
    var body: some View {
        let names = [String(localized: "Easy"), String(localized: "Fat burn"), String(localized: "Cardio"),
                     String(localized: "Hard"), String(localized: "Peak")]
        let weights = ScoreGuideWeights.effortZoneWeightsCopiedFromStrainScorer
        let most = CGFloat(weights.max() ?? 1)
        HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
            ForEach(Array(zip(names, weights).enumerated()), id: \.offset) { i, zone in
                let height = 124 * CGFloat(zone.1) / most
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: min(18, height / 2), style: .continuous)
                        .fill(i == weights.count - 1 ? NeoHue.effort.strong : NeoHue.effort.mid)
                        .frame(height: height)
                    Text(verbatim: zone.0).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Harder heart zones count for more. A minute in the top zone counts five times a minute in the first.")
    }
}

/// The night as one bar, split by how much each part counts.
private struct ScoreGuideParts: View {
    let parts: [ScoreGuideWeights.Part]
    let colors: [Color]

    var body: some View {
        GeometryReader { geo in
            let total = max(0.0001, parts.map(\.weight).reduce(0, +))
            let room = geo.size.width - 4 * CGFloat(max(0, parts.count - 1))
            HStack(spacing: 4) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { i, part in
                    let width = max(0, room * part.weight / total)
                    RoundedRectangle(cornerRadius: min(20, width / 2), style: .continuous).fill(colors[i])
                        .frame(width: width)
                        .overlay(alignment: .leading) {
                            if i == 0 {
                                Text("Time asleep").font(NeoStyle.button).foregroundStyle(Color.white)
                                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 14)
                            }
                        }
                }
            }
        }
        .frame(height: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map(\.spoken).joined(separator: ", "))
    }
}
