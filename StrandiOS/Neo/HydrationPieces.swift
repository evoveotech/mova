import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - The Hydration page. `HydrationView` loads and logs; these only show it.

/// Water with a rippled top. It is drawn once and moved, never redrawn.
private struct HydrationWater: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let wave: CGFloat = 90, lift: CGFloat = 9
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + lift))
        var x = rect.minX
        while x < rect.maxX {
            p.addQuadCurve(to: CGPoint(x: x + wave / 2, y: rect.minY + lift), control: CGPoint(x: x + wave / 4, y: rect.minY - lift))
            p.addQuadCurve(to: CGPoint(x: x + wave, y: rect.minY + lift), control: CGPoint(x: x + wave * 0.75, y: rect.minY + lift * 2))
            x += wave
        }
        p.addLine(to: CGPoint(x: x, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Today as a tank. Full is the goal; past it the water holds and the figures keep counting.
struct HydrationTank: View {
    /// 0 empty, 1 at the goal. The caller animates it.
    let level: Double
    let totalML: Double
    let goalML: Int
    let percent: Int

    private static let height: CGFloat = 430
    private static let full: CGFloat = 338
    private static let goose: CGFloat = 132

    private var surface: CGFloat {
        level > 0 ? Self.height - Self.full * CGFloat(min(1, level)) : Self.height + 20
    }
    private var litres: String { String(format: "%.1f", HydrationGoal.litres(fromML: totalML)) }
    private var goal: String { String(format: "%.1f", HydrationGoal.litres(fromML: Double(goalML))) }

    var body: some View {
        let bird = NeoTopper.size(Self.goose).height
        ZStack(alignment: .topLeading) {
            NeoHue.oxygen.pale
            figures(StrandPalette.textPrimary)
            // The character has the right-hand side to itself, so it cannot reach the figures.
            BreatheCharacter(mood: percent >= 100 ? .party : .steady, width: Self.goose)
                .offset(y: min(Self.height, surface + 24) - bird)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, MovaMetrics.space2)
            water.foregroundStyle(NeoHue.oxygen.solid)
            // The same figures in white, showing only where the water covers them.
            figures(.white).mask(alignment: .topLeading) { water }
        }
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hydration today")
        .accessibilityValue(Text("\(litres) of \(goal) litres") + Text(verbatim: ", ") + Text("\(percent)% of today's goal"))
    }

    private var water: some View {
        HydrationWater().frame(height: Self.height).offset(y: surface - 9)
    }

    private func figures(_ ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Today").font(NeoStyle.name)
            Text(verbatim: litres).font(.system(size: 80, weight: .semibold)).monospacedDigit().frame(height: 84)
            Text("of \(goal) L").font(NeoStyle.headline)
            Spacer(minLength: 0)
            Text(verbatim: "\(percent)%").font(NeoStyle.blockNumber).monospacedDigit()
            Text("of today's goal").font(NeoStyle.name)
            Text("\(Int(totalML)) ml logged today").font(NeoStyle.name)
        }
        .foregroundStyle(ink)
        .lineLimit(1).minimumScaleFactor(0.4)
        .padding(MovaMetrics.space5)
        .padding(.trailing, Self.goose - MovaMetrics.space2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// One of the ready sizes. The water in it shows how much it holds.
struct HydrationVessel: View {
    let name: LocalizedStringResource
    let ml: Int
    let log: () -> Void

    var body: some View {
        Button(action: log) {
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(NeoStyle.name)
                Text("\(ml) ml").font(NeoStyle.label)
                Spacer(minLength: MovaMetrics.space3)
                Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StrandPalette.surfaceRaised)
                    .frame(width: 44, height: 44)
                    .background(StrandPalette.textPrimary, in: Circle())
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(MovaMetrics.space3)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .background(alignment: .bottom) {
                NeoHue.oxygen.mid.frame(height: max(10, 84 * min(1, CGFloat(ml) / CGFloat(HydrationGoal.bottleML))))
            }
            .background(StrandPalette.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel(Text("Log \(String(localized: name))"))
        .accessibilityValue(Text("\(ml) ml"))
    }
}

/// A logged drink: tap to change it, bin to delete it.
struct HydrationRow: View {
    let time: String
    let ml: Int
    /// The day's largest drink, which the bar is drawn against.
    let most: Int
    let edit: () -> Void
    let delete: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: MovaMetrics.space1) {
            Button(action: edit) {
                HStack(spacing: MovaMetrics.space3) {
                    Text(verbatim: time).font(NeoStyle.label).frame(minWidth: 66, alignment: .leading)
                    if size.isAccessibilitySize {
                        Spacer(minLength: 0)
                    } else {
                        GeometryReader { geo in
                            Capsule().fill(NeoHue.oxygen.strong)
                                .frame(width: max(16, geo.size.width * min(1, CGFloat(ml) / CGFloat(max(1, most)))))
                        }
                        .frame(height: 16)
                    }
                    Text("\(ml) ml").font(NeoStyle.name).monospacedDigit().layoutPriority(1)
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(minHeight: NeoStyle.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityLabel("Logged \(ml) millilitres at \(time)")
            .accessibilityHint("Tap to edit the amount")
            Button(role: .destructive, action: delete) {
                Image(systemName: "trash").font(.system(size: 16, weight: .medium))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete the \(ml) millilitre drink logged at \(time)")
        }
        .padding(.trailing, -MovaMetrics.space2)
    }
}

/// Water another app put in Apple Health. It can only be changed there, so nothing here is tappable.
struct HydrationHealthRow: View {
    let ml: Int

    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            NeoSpot("heart", hue: .heart, size: 38)
            VStack(alignment: .leading, spacing: 0) {
                Text("From Apple Health").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text("Edit it in the app that logged it.").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: MovaMetrics.space2)
            Text("\(ml) ml").font(NeoStyle.name).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ml) millilitres from Apple Health. Edit it in the app that logged it.")
    }
}

/// The week as seven small tanks, today last.
struct HydrationWeek: View {
    let days: [(day: String, value: Double)]
    let goalML: Int
    let initial: (String) -> String

    private static let height: CGFloat = 120

    var body: some View {
        // The larger of the goal and the biggest day, so a day past the goal still fits.
        let ceiling = max(Double(max(goalML, 1)), days.map(\.value).max() ?? 0, 1)
        HStack(spacing: 7) {
            ForEach(Array(days.enumerated()), id: \.element.day) { i, item in
                let today = i == days.count - 1
                let fill = item.value > 0 ? max(4, Self.height * min(1, item.value / ceiling)) : 0
                let litres = String(format: "%.1f", HydrationGoal.litres(fromML: item.value))
                VStack(spacing: 6) {
                    ZStack(alignment: .bottom) {
                        NeoHue.oxygen.pale
                        (today ? NeoHue.oxygen.solid : NeoHue.oxygen.mid).frame(height: fill)
                        Text(verbatim: item.value > 0 ? litres : "–")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(today && fill > 28 ? Color.white : StrandPalette.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.bottom, 8)
                    }
                    .frame(height: Self.height)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Text(verbatim: initial(item.day)).font(NeoStyle.label)
                        .foregroundStyle(today ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.value > 0 ? Text("\(initial(item.day)): \(litres) litres")
                                                   : Text(verbatim: "\(initial(item.day)): ") + Text("No data"))
            }
        }
        .neoBlock()
    }
}

/// Sets an amount, for one drink or for the custom size.
struct HydrationAmount: View {
    let title: LocalizedStringKey
    @Binding var ml: Int
    let range: ClosedRange<Int>
    let step: Int
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space5) {
                Text(title).font(NeoStyle.headline).accessibilityAddTraits(.isHeader)
                HStack(spacing: MovaMetrics.space2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "\(ml)").font(NeoStyle.heroNumber).monospacedDigit()
                        Text("ml").font(NeoStyle.number)
                    }
                    .lineLimit(1).minimumScaleFactor(0.4)
                    Spacer(minLength: 0)
                    button("minus", -step)
                    button("plus", step)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Amount in millilitres")
                .accessibilityValue("\(ml) millilitres")
                .accessibilityAdjustableAction { change(by: $0 == .increment ? step : -step) }
                BreatheRow {
                    Button("Cancel", action: cancel).buttonStyle(BreatheWideStyle(kind: .light))
                    Button("Save", action: save).buttonStyle(BreatheWideStyle())
                }
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(MovaMetrics.space5)
            .padding(.top, MovaMetrics.space3)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(NeoHue.oxygen.mid.ignoresSafeArea())
        .presentationDetents([.height(290), .large])
        .presentationDragIndicator(.visible)
    }

    private func change(by amount: Int) {
        ml = min(range.upperBound, max(range.lowerBound, ml + amount))
    }

    private func button(_ symbol: String, _ amount: Int) -> some View {
        Button { change(by: amount) } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .frame(width: 56, height: 56)
                .movaGlassIconDisc { Circle().fill(StrandPalette.surfaceRaised) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
    }
}
