import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - The Calm me tab

/// The coloured top of the tab: the start button before a session, the falling heart rate during one.
struct BreatheCalmTop: View {
    @ObservedObject var controller: BiofeedbackController
    let canBuzz: Bool
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if case .calmMe = controller.session { BreatheCalmLive(controller: controller) } else { ready }
    }

    /// Needs the encrypted channel, and a resting heart rate to start from.
    private var canRun: Bool { canBuzz && (model.bpm.map { $0 >= 55 && $0 <= 120 } ?? false) }

    @ViewBuilder private var ready: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Calm me").font(NeoStyle.name)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\(Int(HRDownPacer.Config.default.maxDurationSeconds / 60))").font(NeoStyle.heroNumber)
                    Text("min").font(NeoStyle.number)
                }
                Text(canRun ? "Ready" : canBuzz ? "Waiting for a resting heart rate" : "Strap needed").font(NeoStyle.bodyStrong)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            BreatheCharacter(mood: .steady, width: 150)
        }
        .padding(.horizontal, MovaMetrics.space1)
        if !canBuzz {
            note("Connect your strap. Calm me is a felt rhythm on the wrist, so it needs a bonded connection.")
        } else if !canRun {
            note("Waiting for a resting heart rate. Start a live reading first, or come back when you're still.")
        }
        Button("Start") { controller.startCalmMe() }
            .buttonStyle(BreatheWideStyle())
            .disabled(!canRun)
            .accessibilityLabel("Calm me · 3 min")
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        BreatheNote(text, font: NeoStyle.body)
    }
}

private struct BreatheCalmLive: View {
    @ObservedObject var controller: BiofeedbackController
    @EnvironmentObject private var model: AppModel
    /// The last heart rate seen in each twelfth of the session. Only for the picture.
    @State private var steps: [Int?] = Array(repeating: nil, count: 12)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settling").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: MovaMetrics.space2)
                BreatheTag(String(localized: "Live"))
            }
            HStack(alignment: .lastTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.bpm.map { "\($0)" } ?? "–").font(.system(size: 92, weight: .semibold)).monospacedDigit()
                    Text("bpm").font(NeoStyle.headline)
                }
                Spacer(minLength: MovaMetrics.space2)
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Target").font(NeoStyle.name)
                    Text(controller.calmTargetBpm.map { String(format: "%.0f", $0) } ?? "–")
                        .font(.system(size: 44, weight: .semibold)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.5)
        }
        .padding(.horizontal, MovaMetrics.space1)
        BreatheCalmBars(steps: steps, target: controller.calmTargetBpm)
        if let start = controller.calmStartHR {
            Text("Started at \(start) bpm · the rhythm trails your heart down.")
                .font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, MovaMetrics.space1)
        }
        Button("Stop") { controller.stop() }.buttonStyle(BreatheWideStyle())
            .onAppear { record() }
            .onChange(of: controller.elapsedSeconds) { _, _ in record() }
    }

    private func record() {
        guard let bpm = model.bpm else { return }
        let each = HRDownPacer.Config.default.maxDurationSeconds / Double(steps.count)
        let i = min(steps.count - 1, max(0, Int(Double(controller.elapsedSeconds) / each)))
        if steps[i] != bpm { steps[i] = bpm }
    }
}

/// Heart rate through the session, with the target as a line. The character stands on the newest bar.
private struct BreatheCalmBars: View {
    let steps: [Int?]
    let target: Double?

    private static let goose: CGFloat = 112
    private static let height: CGFloat = 220

    private var range: ClosedRange<Double> {
        let all = steps.compactMap { $0.map(Double.init) } + (target.map { [$0] } ?? [])
        let low = all.min() ?? 0, high = all.max() ?? 1
        return low...max(high, low + 8)
    }

    private func top(_ bpm: Double) -> CGFloat {
        let head = NeoTopper.size(Self.goose).height
        return head + (Self.height - head - 56) * (1 - NeoGraph.fraction(bpm, in: range))
    }

    var body: some View {
        GeometryReader { geo in
            let step = (geo.size.width + 6) / CGFloat(steps.count)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    if let target {
                        ctx.fill(Path(roundedRect: CGRect(x: 0, y: top(target), width: size.width, height: 5), cornerRadius: 2.5),
                                 with: .color(NeoStyle.trackOnHue))
                    }
                    let newest = steps.lastIndex { $0 != nil }
                    for (i, bpm) in steps.enumerated() {
                        guard let bpm else { continue }
                        let y = top(Double(bpm)), wide = step - 6
                        ctx.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step, y: y, width: wide, height: size.height - y),
                                      cornerRadius: wide / 2),
                                 with: .color(i == newest ? NeoHue.heart.strong : NeoHue.heart.mid))
                    }
                }
                if let newest = steps.lastIndex(where: { $0 != nil }), let bpm = steps[newest] {
                    let middle = CGFloat(newest) * step + (step - 6) / 2
                    BreatheCharacter(mood: .steady, width: Self.goose)
                        .offset(x: min(geo.size.width - Self.goose + 10, max(-10, middle - Self.goose / 2)),
                                y: top(Double(bpm)) - NeoTopper.size(Self.goose).height + 4)
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate this session")
        .accessibilityValue(steps.compactMap { $0.map(String.init) }.joined(separator: ", "))
    }
}

/// The rest of the tab: how the last one went, and what this is.
struct BreatheCalmNotes: View {
    @ObservedObject var controller: BiofeedbackController

    var body: some View {
        if let outcome = controller.calmOutcome, controller.session != .calmMe {
            HStack(alignment: .top, spacing: MovaMetrics.space3) {
                NeoSpot(controller.calmDidNotFall ? "minus" : "checkmark",
                          hue: controller.calmDidNotFall ? .plain : .charge, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(outcome).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    if controller.calmDidNotFall {
                        Text("That's normal. A paced breath often settles things when a metronome alone doesn't.")
                            .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .neoBlock()
            .accessibilityElement(children: .combine)
        }
        NeoSectionTitle("How it works")
        BreatheNote("The strap buzzes a gentle rhythm just below your current heart rate, a felt metronome to relax toward. It trails your heart down rather than yanking it, and stops on its own.",
                    font: NeoStyle.body)
        Text("A relaxation rhythm, not cardiac control. It never paces below a safe rate and you can stop anytime. If your heart rate doesn't settle, we'll say so plainly.")
            .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .neoBlock(.warm)
    }
}
