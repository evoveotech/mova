import SwiftUI
import StrandDesign

// MARK: - The running lift session: its blocks

/// The rest between two sets, drawn in the gap where it happens.
struct LiftRestBand: View {
    let total: Int
    let remaining: (Int) -> Int

    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Rest period").font(NeoStyle.name)
                Text("of \(LiftFormat.duration(total))").font(NeoStyle.caption)
            }
            Spacer(minLength: 0)
            LiftRunningClock(seconds: remaining)
                .font(.system(.largeTitle, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .padding(.horizontal, MovaMetrics.space4)
        .padding(.vertical, MovaMetrics.space2)
        .frame(maxWidth: .infinity, minHeight: 62)
        .background(NeoHue.warm.mid, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A live figure in the pinned bar, over its name.
struct LiftBarFigure<Value: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            value().font(.system(.title2, weight: .semibold)).foregroundStyle(StrandPalette.textPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Always at the bottom of the session: the clocks, undo, the one action, and the way to finish.
struct LiftControlBar<Figures: View>: View {
    let action: LocalizedStringKey
    let canUndo: Bool
    let undo: () -> Void
    let advance: () -> Void
    let finish: () -> Void
    @ViewBuilder let figures: () -> Figures

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space2) {
                figures()
                NeoIconButton(symbol: "arrow.uturn.backward", label: "Undo", action: undo)
                    .disabled(!canUndo)
                    .opacity(canUndo ? 1 : 0.4)
            }
            HStack(spacing: MovaMetrics.space2) {
                Button(action, action: advance).buttonStyle(LiftButtonStyle(height: 60))
                Button("Finish", action: finish).buttonStyle(LiftButtonStyle(kind: .light, height: 60))
                    .frame(width: 112)
            }
        }
        // The bar must leave room for the sets above it, however large the text is.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, MovaMetrics.screenHPadding)
        .padding(.top, 18)
        .padding(.bottom, MovaMetrics.space2)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
                .fill(NeoHue.effort.pale)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Sets nobody started, and the one choice that covers them all.
struct LiftUnfinishedBlock<Choice: View>: View {
    let count: Int
    let savesNothing: Bool
    @ViewBuilder let choice: () -> Choice

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space3) {
                Text("\(count)").font(.system(size: 48, weight: .semibold)).monospacedDigit()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Unfinished sets").font(NeoStyle.name)
                    Text("Sets not started").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .accessibilityElement(children: .combine)
            choice()
            LiftCaption("Completing saves them with the grey numbers shown. Discarding keeps them out of every figure; they stay under Edit sets as zeros you can fill in later.")
            if savesNothing {
                Text("Every set would be a zero, so discarding saves no session and no workout.")
                    .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(MovaMetrics.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NeoHue.warm.pale, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .neoBlock()
    }
}

/// One change the program would keep: before, then after. A new exercise has no before.
struct LiftProgramChange: View {
    let exercise: String
    let before: Int?
    let after: Int
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: MovaMetrics.space2))
        layout {
            Text(exercise).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: MovaMetrics.space2) {
                LiftTag(text: before.map { Text("\($0) sets") } ?? Text("New"))
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary).accessibilityHidden(true)
                LiftTag(text: Text("\(after) sets"), fill: NeoHue.effort.solid, ink: .white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(before.map { Text("\(exercise): \($0) → \(after) sets") }
                            ?? Text("New: \(exercise) · sets: \(after)"))
    }
}

/// The session while its page is closed: tap to open it, or close the set from here.
struct LiftMiniBar<Clock: View>: View {
    let exercise: String
    let status: String
    let next: String
    let resting: Bool
    let open: () -> Void
    let advance: () -> Void
    @ViewBuilder let clock: () -> Clock

    var body: some View {
        HStack(spacing: MovaMetrics.space2) {
            Button(action: open) {
                HStack(spacing: MovaMetrics.space2) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(exercise).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Text(status).font(NeoStyle.caption).foregroundStyle(StrandPalette.textPrimary)
                        Text(next).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 2) {
                        LiftHeartRate(style: .compact)
                        // As wide as the longest clock under an hour, so the words do not shift.
                        Text(verbatim: "00:00").monospacedDigit().hidden()
                            .overlay(alignment: .trailing) { clock().fixedSize() }
                            .font(NeoStyle.factNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open the running session")
            Button(action: advance) {
                Image(systemName: "checkmark").font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .frame(width: 50, height: 50)
                    .background(resting ? NeoHue.warm.solid : NeoHue.effort.solid, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(resting ? NeoHue.warm.pale : NeoHue.effort.pale,
                    in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
    }
}
