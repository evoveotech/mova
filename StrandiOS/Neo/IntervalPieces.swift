import SwiftUI
import StrandDesign

// MARK: - The Intervals page. `IntervalTimerView` keeps the clock and the buzzes and hands the figures over.

enum IntervalStep {
    case work, rest, done

    var name: LocalizedStringKey {
        switch self {
        case .work: return "Work"
        case .rest: return "Rest"
        case .done: return "Done"
        }
    }

    var color: Color {
        switch self {
        case .work: return NeoHue.effort.solid
        case .rest: return NeoHue.rest.solid
        case .done: return NeoHue.charge.solid
        }
    }
}

/// The coloured top: the step, the countdown and the two buttons.
struct IntervalTop: View {
    let step: IntervalStep
    let round: Int
    let rounds: Int
    let remaining: Int
    /// 0 to 1 through the current step.
    let progress: Double
    let running: Bool
    /// Stopped part way, as opposed to not started yet.
    let paused: Bool
    let canReset: Bool
    let toggle: () -> Void
    let reset: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(step.name).font(BreatheType.phase)
                if paused { BreatheTag(String(localized: "Paused")) }
            }
            Spacer(minLength: MovaMetrics.space2)
            VStack(alignment: .trailing, spacing: 0) {
                Text("Round").font(NeoStyle.name)
                Text("\(round) of \(rounds)").font(.system(size: 30, weight: .semibold)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .foregroundStyle(.white)
        .padding(.horizontal, MovaMetrics.space1)

        IntervalCountdown(step: step, remaining: remaining, moving: running)
        NeoCompareBar(step == .done ? 1 : progress, color: .white, track: .white.opacity(0.45), height: 20)
            .accessibilityHidden(true)

        BreatheRow {
            Button(running ? "Pause" : step == .done ? "Restart" : "Start", action: toggle)
                .buttonStyle(BreatheWideStyle())
            Button("Reset", action: reset)
                .buttonStyle(BreatheWideStyle(kind: .light))
                .disabled(!canReset)
        }
    }
}

/// The big number. On its own, so each second redraws this and little else.
private struct IntervalCountdown: View {
    let step: IntervalStep
    let remaining: Int
    let moving: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if step == .done {
                    Image(systemName: "checkmark").font(.system(size: 116, weight: .heavy))
                } else {
                    Text(verbatim: "\(remaining)").font(.system(size: 168, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.4)
                }
            }
            .frame(height: 158)
            Text(step == .done ? "Session done" : "seconds left").font(NeoStyle.name)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 128)
        .padding(.leading, MovaMetrics.space1)
        .padding(.bottom, MovaMetrics.space8)
        .overlay(alignment: .bottomTrailing) {
            BreatheCharacter(mood: step == .done ? .party : step == .work && moving ? .train : .steady, width: 190)
                .offset(x: MovaMetrics.space4, y: MovaMetrics.space4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step == .done ? Text("Session done") : Text("\(remaining) seconds left"))
    }
}

/// The whole session: a tall bar per work block, a short one per rest, filling as it goes.
struct IntervalSession: View {
    let work: Int
    let rest: Int
    let rounds: Int
    let elapsed: Int
    let planned: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Session").font(NeoStyle.name)
                    Text(Self.clock(elapsed)).font(NeoStyle.blockNumber).monospacedDigit()
                }
                Spacer(minLength: MovaMetrics.space2)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("of \(Self.clock(planned))")
                    Text("\(Self.clock(planned - elapsed)) remaining")
                }
                .font(NeoStyle.body).monospacedDigit()
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .accessibilityElement(children: .combine)
            Canvas { ctx, size in draw(&ctx, size) }
                .frame(height: 92)
                .accessibilityElement()
                .accessibilityLabel("Session progress")
                .accessibilityValue("\(planned > 0 ? Int((Double(elapsed) / Double(planned) * 100).rounded()) : 0) percent")
            NeoKey([.init(String(localized: "Work \(work)s"), NeoHue.effort.strong),
                      .init(String(localized: "Rest \(rest)s"), NeoHue.rest.strong),
                      .init(String(localized: "Still to do"), NeoHue.effort.pale)])
        }
        .neoBlock()
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let gap: CGFloat = rounds > 16 ? 1.5 : 4, base: CGFloat = 70
        // Widths follow the seconds, but a short step never thins out to nothing.
        let ratio = min(4, max(0.35, Double(rest) / Double(max(1, work))))
        let room = size.width - gap * CGFloat(2 * rounds - 2)
        let w = room / (CGFloat(rounds) + CGFloat(rounds - 1) * ratio), r = w * ratio
        var x: CGFloat = 0
        for i in 0..<rounds {
            let start = i * (work + rest)
            bar(&ctx, CGRect(x: x, y: 0, width: w, height: base), Double(elapsed - start) / Double(max(1, work)), .effort)
            if rounds <= 10 || i == 0 || (i + 1) % 5 == 0 {
                let now = elapsed >= start && elapsed < start + work + rest
                ctx.draw(Text(verbatim: "\(i + 1)").font(.system(size: 13, weight: now ? .semibold : .regular))
                    .foregroundColor(now ? StrandPalette.textPrimary : StrandPalette.textSecondary),
                         at: CGPoint(x: x + w / 2, y: base + 14))
            }
            x += w + gap
            guard i < rounds - 1 else { continue }
            bar(&ctx, CGRect(x: x, y: base * 0.6, width: r, height: base * 0.4),
                Double(elapsed - start - work) / Double(max(1, rest)), .rest)
            x += r + gap
        }
    }

    private func bar(_ ctx: inout GraphicsContext, _ rect: CGRect, _ done: Double, _ hue: NeoHue) {
        let shape = Path(roundedRect: rect, cornerRadius: min(9, rect.width / 2), style: .continuous)
        ctx.fill(shape, with: .color(hue.pale))
        guard done > 0 else { return }
        ctx.drawLayer { layer in
            layer.clip(to: shape)
            let h = rect.height * min(1, done)
            layer.fill(Path(CGRect(x: rect.minX, y: rect.maxY - h, width: rect.width, height: h)), with: .color(hue.strong))
        }
    }
}

/// Work, rest or rounds, with a step up above the number and a step down below it.
struct IntervalDial: View {
    let name: LocalizedStringKey
    let unit: LocalizedStringKey
    let hue: NeoHue
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        VStack(spacing: MovaMetrics.space2) {
            button("plus", step, "Increase")
            VStack(spacing: 0) {
                Text(name).font(NeoStyle.name)
                Text(verbatim: "\(value)").font(.system(size: 42, weight: .semibold)).monospacedDigit()
                Text(unit).font(NeoStyle.label)
                Text("\(range.lowerBound) to \(range.upperBound)").font(NeoStyle.label)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.5)
            button("minus", -step, "Decrease")
        }
        .padding(MovaMetrics.space2)
        .frame(maxWidth: .infinity)
        .background(hue.pale, in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(Text(verbatim: "\(value) ") + Text(unit))
        .accessibilityAdjustableAction { change(by: $0 == .increment ? step : -step) }
    }

    private func change(by amount: Int) {
        value = min(range.upperBound, max(range.lowerBound, value + amount))
    }

    private func button(_ symbol: String, _ amount: Int, _ label: LocalizedStringKey) -> some View {
        Button { change(by: amount) } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                .background(StrandPalette.surfaceRaised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!range.contains(value + amount))
        .accessibilityLabel(label)
    }
}

/// What the timer turns to next, in that step's own colour.
struct IntervalNext: View {
    let step: IntervalStep
    let seconds: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(step.name).font(NeoStyle.headline)
            if step == .done {
                Image(systemName: "checkmark").font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(step.color)
                    .frame(width: 46, height: 46)
                    .background(.white, in: Circle())
                    .padding(.vertical, 6)
            } else {
                Text(verbatim: "\(seconds)").font(NeoStyle.heroNumber).lineLimit(1).minimumScaleFactor(0.5)
            }
            Group {
                switch step {
                case .work: Text("Three buzzes to go")
                case .rest: Text("A short buzz to ease off")
                case .done: Text("One long buzz at the end")
                }
            }
            .font(NeoStyle.name)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(step.color, in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
