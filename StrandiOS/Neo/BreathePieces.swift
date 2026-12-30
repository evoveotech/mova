import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - The Breathe tab's own pieces. `BreathingView` runs the session and hands the figures over.

/// Discs that open on the inhale and close on the exhale. Each phase is one scale animation that lasts as
/// long as the phase; between phases nothing here is touched.
struct BreatheCircles<Middle: View>: View {
    /// 0 closed, 1 open.
    let progress: CGFloat
    /// How long the move to `progress` takes. Zero jumps.
    let seconds: Double
    var size: CGFloat = 336
    @ViewBuilder let middle: () -> Middle

    var body: some View {
        ZStack {
            disc(NeoHue.rest.mid, 1, closed: 0.66)
            disc(NeoHue.rest.pale, 0.8, closed: 0.78)
            Circle().fill(StrandPalette.surfaceRaised).frame(width: size * 0.595, height: size * 0.595)
            middle()
        }
        .frame(width: size, height: size)
        .frame(maxWidth: .infinity)
    }

    private func disc(_ color: Color, _ share: CGFloat, closed: CGFloat) -> some View {
        Circle().fill(color)
            .scaleEffect(closed + (1 - closed) * progress)
            .animation(seconds > 0 ? .easeInOut(duration: seconds) : nil, value: progress)
            .frame(width: size * share, height: size * share)
    }
}

/// Follows a session the biofeedback controller is running: a resonance sweep, or a check-in's minute.
/// It listens to the same cue that fires the buzz, so the two cannot drift apart.
struct BreatheCue: View {
    @ObservedObject var controller: BiofeedbackController
    let bpm: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var seconds = 0.0

    var body: some View {
        VStack(spacing: MovaMetrics.space2) {
            if !reduceMotion {
                BreatheCircles(progress: progress, seconds: seconds, size: 168) { BreatheCharacter(mood: .steady, width: 100) }
            }
            Text(controller.phase == .exhale ? "Breathe out" : "Breathe in")
                .font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
            if reduceMotion {
                BreatheBeat(stages: [BreathStage(type: .inhale, durationMs: Int(length(.inhale) * 1000)),
                                     BreathStage(type: .exhale, durationMs: Int(length(.exhale) * 1000))],
                            current: controller.phase == .exhale ? 1 : 0, height: 22)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { move(controller.phase) }
        .onChange(of: controller.phase) { _, phase in move(phase) }
    }

    private func length(_ phase: BreathPhase) -> Double {
        let cycle = 60 / max(bpm, 0.1), inhale = BreathPacer.defaultInhaleFraction
        return cycle * (phase == .exhale ? 1 - inhale : inhale)
    }

    private func move(_ phase: BreathPhase) {
        guard phase == .inhale || phase == .exhale else { return }
        seconds = length(phase)
        progress = phase == .inhale ? 1 : 0
    }
}

/// The minute a stress check-in starts, with a way to stop it.
struct BreatheCueCard: View {
    @ObservedObject var controller: BiofeedbackController

    var body: some View {
        if case .resonanceSession(let bpm) = controller.session {
            VStack(spacing: MovaMetrics.space3) {
                BreatheCue(controller: controller, bpm: bpm)
                Text("\(String(format: "%.1f", bpm)) br/min").font(NeoStyle.label)
                    .foregroundStyle(StrandPalette.textSecondary)
                Button("Stop") { controller.stop() }.buttonStyle(BreatheWideStyle())
            }
            .neoBlock(.rest)
        }
    }
}

/// Heart rate on its own, so a new beat redraws one tile and not the page.
struct BreatheHeartFact: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        NeoFact("Heart rate", value: model.bpm.map { "\($0)" }, unit: "bpm")
    }
}

/// How the HRV reading stands, as four steps with the current one filled.
struct BreatheCoherence: View {
    let names: [String]
    /// The app's own word for the reading, or its "No data".
    let label: String
    let percent: Int

    var body: some View {
        let now = names.firstIndex(of: label)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Coherence estimate").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: MovaMetrics.space2)
                BreatheTag(label)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: MovaMetrics.space4, style: .continuous)
                            .fill(i == now ? NeoHue.rest.strong : i < (now ?? 0) ? NeoHue.rest.mid : NeoStyle.trackOnHue)
                            .frame(height: 30 + CGFloat(i) * 16)
                        Text(name).font(Font.system(.footnote, weight: i == now ? .semibold : .regular))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Coherence estimate")
            .accessibilityValue(now == nil ? Text(label) : Text("\(label), \(percent) percent"))
            Text("Estimate only: a higher RMSSD while paced usually means your parasympathetic \"rest\" branch is engaging. It is not a clinical reading; trends over a session matter more than any single number.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock(.rest)
    }
}

/// How the last session went.
struct BreatheOutcome: View {
    let line: String
    let change: String?

    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            NeoSpot("wind", hue: .rest, size: 40)
            Text(line).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let change { BreatheTag(change, fill: NeoHue.rest.pale) }
        }
        .neoBlock(padding: 14)
        .accessibilityElement(children: .combine)
    }
}
