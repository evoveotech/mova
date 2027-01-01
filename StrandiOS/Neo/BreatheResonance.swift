import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - The Resonance tab: the locked pace, the sweep that finds it, and what it means

struct BreatheResonance: View {
    @ObservedObject var controller: BiofeedbackController
    let lockedBpm: Double?
    let bonded: Bool

    var body: some View {
        if let result = controller.lastSweep {
            resultCard(result)
        } else if let lockedBpm {
            lockedCard(lockedBpm)
        }

        let known = controller.lastSweep != nil || lockedBpm != nil
        let haptics = String(localized: bonded ? "Haptics on" : "Visual only")
        if known {
            NeoSectionTitle("Measure again", note: haptics)
        } else {
            NeoSectionTitle("Measure your pace", note: haptics)
        }
        if case .resonanceSweep(let bpm, let index, let count) = controller.session {
            BreatheSweepCard(controller: controller, bpm: bpm, index: index, count: count)
        } else {
            BreatheRow {
                sweepButton("Full sweep", minutes: 13, spoken: "Full sweep · ~13 min", dark: true, quick: false)
                sweepButton("Quick sweep", minutes: 7, spoken: "Quick sweep · ~7 min", dark: false, quick: true)
            }
        }
        BreatheNote("Sit still and breathe with the buzz. You can stop anytime; a stopped sweep won't lock a pace.",
                    font: NeoStyle.body)
        if !bonded {
            BreatheState(title: "Strap not connected",
                         message: "Connect your strap for the felt cue. The sweep paces you with one buzz on the inhale, two on the exhale.")
        }

        NeoSectionTitle("Find your resonance pace")
        BreatheNote("Everyone has a breathing pace (usually between 4.5 and 7 breaths a minute) where the heart's rhythm swings the most with each breath. We pace you through a few candidate paces, measure how your HRV responds, and lock the one that resonates best for you.",
                    font: NeoStyle.body)
        Text("Estimate from PPG-derived R-R: relaxation guidance, not a clinical reading. Your pace drifts, so we date it and you can re-measure anytime.")
            .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .neoBlock(.warm)
    }

    private func sweepButton(_ title: LocalizedStringKey, minutes: Int, spoken: LocalizedStringKey,
                             dark: Bool, quick: Bool) -> some View {
        Button { controller.startSweep(quick: quick) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(NeoStyle.name)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: "~\(minutes)").font(NeoStyle.blockNumber)
                    Text("min").font(NeoStyle.unit)
                }
            }
            .foregroundStyle(dark ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(dark ? StrandPalette.textPrimary : NeoHue.rest.mid,
                        in: RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel(spoken)
    }

    private func pace(_ bpm: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%.1f", bpm)).font(NeoStyle.heroNumber).monospacedDigit()
            Text("a minute").font(NeoStyle.number)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(String(format: "%.1f", bpm)) br/min"))
    }

    private func title(_ text: LocalizedStringKey, tag: LocalizedStringResource) -> some View {
        HStack {
            Text(text).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: MovaMetrics.space2)
            BreatheTag(String(localized: tag))
        }
    }

    private func words(_ text: Text) -> some View {
        text.font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func resultCard(_ result: ResonanceEngine.SweepResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if result.didLock {
                title("Your resonance pace", tag: "Locked")
            } else {
                title("Couldn't lock today", tag: "Fallback")
            }
            pace(result.lockedBpm)
            if !result.didLock {
                words(Text("Not enough clean beat data to lock a pace today. Try again rested, sitting still with the strap snug. For now we'll pace you at 5.5 br/min (coherence)."))
            }
            BreatheResponse(scores: result.scores, locked: result.didLock ? result.lockedBpm : nil)
            words(Text("How strongly your heart responded (RSA) at each pace."))
            if result.didLock, let date = BiofeedbackPrefs.lockedPaceDate {
                words(Text("Locked \(date.formatted(date: .abbreviated, time: .omitted)) · paces drift, re-measure anytime."))
                words(Text("Switch to Breathe to use it."))
            }
        }
        .neoBlock(.breath, radius: NeoStyle.heroRadius)
    }

    private func lockedCard(_ bpm: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("Your locked pace", tag: "Locked")
            HStack(alignment: .bottom) {
                pace(bpm)
                Spacer(minLength: 0)
                BreatheCharacter(mood: .steady, width: 116)
            }
            if let date = BiofeedbackPrefs.lockedPaceDate {
                words(Text("Locked \(date.formatted(date: .abbreviated, time: .omitted)). Switch to Breathe to use it, or measure again below."))
            }
        }
        .neoBlock(.breath, radius: NeoStyle.heroRadius)
    }
}

/// A sweep under way. It takes the place of the two buttons.
private struct BreatheSweepCard: View {
    @ObservedObject var controller: BiofeedbackController
    let bpm: Double
    let index: Int
    let count: Int

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Pace \(index + 1) of \(count), \(String(format: "%.1f", bpm)) a minute")
                    .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: MovaMetrics.space2)
                BreatheTag(String(localized: "Live"), fill: NeoHue.rest.pale)
            }
            // A new pace starts the cue afresh.
            BreatheCue(controller: controller, bpm: bpm).id(index)
            HStack(spacing: 5) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule().fill(i < index ? NeoHue.rest.strong : i == index ? NeoHue.rest.mid : NeoHue.rest.pale)
                        .frame(height: 20)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Sweep progress")
            .accessibilityValue("\(Int(controller.sweepProgress * 100)) percent")
            Button("Stop sweep") { controller.stop() }.buttonStyle(BreatheWideStyle(kind: .stop))
        }
        .neoBlock()
    }
}

/// The heart's response at each pace tried. The locked one is solid, with the character standing on it.
private struct BreatheResponse: View {
    let scores: [ResonanceEngine.PaceScore]
    let locked: Double?

    private static let goose: CGFloat = 108
    private static let foot: CGFloat = 26
    private var room: CGFloat { locked == nil ? 8 : NeoTopper.size(Self.goose).height }
    private var height: CGFloat { 190 + room }

    private func bar(_ width: CGFloat) -> (wide: CGFloat, step: CGFloat) {
        let n = CGFloat(max(1, scores.count)), wide = min(72, (width - 8 * (n - 1)) / n)
        return (wide, n > 1 ? (width - wide) / (n - 1) : 0)
    }

    private func top(_ rsa: Double) -> CGFloat {
        let most = max(scores.compactMap(\.rsaAmplitude).max() ?? 1, 0.0001), base = height - Self.foot
        return base - max(34, (base - room) * CGFloat(rsa / most))
    }

    var body: some View {
        GeometryReader { geo in
            let g = bar(geo.size.width)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in draw(&ctx, size) }
                if let i = scores.firstIndex(where: { $0.bpm == locked }), let rsa = scores[i].rsaAmplitude {
                    let middle = CGFloat(i) * g.step + g.wide / 2
                    BreatheCharacter(mood: .steady, width: Self.goose)
                        .offset(x: min(geo.size.width - Self.goose + 10, max(-10, middle - Self.goose / 2)), y: top(rsa) - room + 4)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("RSA response by pace")
        .accessibilityValue(spoken)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let g = bar(size.width), base = height - Self.foot
        for (i, score) in scores.enumerated() {
            let on = score.bpm == locked, x = CGFloat(i) * g.step, middle = x + g.wide / 2
            let y = score.rsaAmplitude.map(top) ?? base - 10
            ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: g.wide, height: base - y),
                          cornerRadius: min(18, (base - y) / 2), style: .continuous),
                     with: .color((on ? NeoHue.rest.strong : NeoHue.rest.mid).opacity(score.scored ? 1 : 0.5)))
            let value = Text(score.rsaAmplitude.map { String(format: "%.1f", $0) } ?? "–")
                .font(StrandFont.style(.subheadline, weight: .bold))
                .foregroundColor(on ? NeoStyle.trackOnHue : StrandPalette.textPrimary)
            ctx.draw(value, at: CGPoint(x: middle, y: score.scored ? y + 18 : y - 12))
            ctx.draw(Text(String(format: "%.1f", score.bpm)).font(.system(size: 14, weight: on ? .heavy : .semibold))
                .foregroundColor(on ? StrandPalette.textPrimary : StrandPalette.textSecondary),
                     at: CGPoint(x: middle, y: height - 9))
        }
    }

    private var spoken: String {
        scores.map { s in
            let v = s.rsaAmplitude.map { String(format: "%.1f", $0) } ?? String(localized: "unscored")
            return String(localized: "\(String(format: "%.1f", s.bpm)) breaths per minute: \(v)")
        }.joined(separator: ", ")
    }
}
