import SwiftUI
import StrandDesign

// MARK: - MOVA Insights: mood and caffeine
//
// `MindSection` and `CaffeineLogCard` keep the answers and the arithmetic; the drawing is here.

/// A mood as a few strokes on a round face. The stored value stays 1 to 5.
struct InsightsFace: View {
    let value: Int
    let chosen: Bool
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            Circle().fill(chosen ? NeoHue.rest.solid : NeoStyle.trackOnHue)
            FaceEyes().fill(ink)
            FaceLines(value: value).stroke(ink, style: StrokeStyle(lineWidth: size / 14, lineCap: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var ink: Color { chosen ? .white : StrandPalette.textPrimary }

    private struct FaceEyes: Shape {
        func path(in rect: CGRect) -> Path {
            let u = rect.width / 28
            var p = Path()
            for x in [9.5, 18.5] { p.addEllipse(in: CGRect(x: (x - 1.6) * u, y: 9.9 * u, width: 3.2 * u, height: 3.2 * u)) }
            return p
        }
    }

    private struct FaceLines: Shape {
        let value: Int
        func path(in rect: CGRect) -> Path {
            let u = rect.width / 28
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * u, y: y * u) }
            let mouths = [(20.5, 14.5), (19.5, 15.5), (18, 18), (17, 20.5), (16, 23)]
            let (ends, middle) = mouths[min(5, max(1, value)) - 1]
            var p = Path()
            p.move(to: at(9.5, ends))
            p.addQuadCurve(to: at(18.5, ends), control: at(14, middle))
            if value <= 1 {
                p.move(to: at(7.5, 8.5)); p.addLine(to: at(11.5, 6.7))
                p.move(to: at(20.5, 8.5)); p.addLine(to: at(16.5, 6.7))
            }
            return p
        }
    }
}

struct InsightsMoodBlock: View {
    struct Link: Identifiable {
        let id: String
        let text: String
        let strength: String
        let r: Double
        let n: Int
    }

    let mood: Int?
    let checkIns: Int
    let links: [Link]
    @Binding var editing: Bool
    let select: (Int) -> Void

    private var asking: Bool { mood == nil || editing }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Text("How's your mood today?").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            HStack(alignment: .top, spacing: 4) {
                ForEach(MoodStore.scale, id: \.self) { face($0) }
            }
            if let mood, !editing {
                HStack {
                    Text("Today is \(MoodStore.label(for: mood)), \(mood) of 5")
                        .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: MovaMetrics.space2)
                    Button("Edit") { editing = true }
                        .buttonStyle(NeoButtonStyle(filled: false))
                        .accessibilityLabel("Edit today's mood")
                }
            }
            if !links.isEmpty {
                Text("What tracks your mood, \(checkIns) check-ins").font(NeoStyle.name)
                    .foregroundStyle(StrandPalette.textPrimary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10, alignment: .top)], spacing: 10) {
                    ForEach(links) { tile($0) }
                }
            }
            InsightsText(String(localized: "Self-tracking, not a clinical assessment. If low mood persists, talk to a professional. You deserve support."))
        }
        .neoBlock(.rest)
    }

    private func face(_ value: Int) -> some View {
        let chosen = mood == value
        return Button { select(value) } label: {
            VStack(spacing: 5) {
                InsightsFace(value: value, chosen: chosen)
                Text(MoodStore.label(for: value)).font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        // Once answered, the faces only show the answer until Edit is tapped.
        .allowsHitTesting(asking)
        .accessibilityLabel("\(MoodStore.label(for: value)), mood \(value) of 5")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityHidden(!asking)
    }

    private func tile(_ link: Link) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((link.r > 0 ? "+" : "\u{2212}") + String(format: "%.2f", abs(link.r)))
                .font(NeoStyle.factNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
            InsightsText("\(link.text) " + String(localized: "\(link.strength) link, \(link.n) days."))
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(NeoStyle.trackOnHue, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Caffeine

/// What is left of the logged caffeine, hour by hour. The first bar is now.
struct InsightsCaffeineBars: View {
    /// Starts at `now`, one value an hour.
    let left: [(time: String, mg: Double)]

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(left.enumerated()), id: \.offset) { i, hour in
                let top = max(left.first?.mg ?? 1, 1)
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: hour.mg > 0 ? 13 : 3, style: .continuous)
                        .fill(i == 0 ? NeoHue.warm.strong : NeoHue.warm.mid)
                        .frame(height: hour.mg > 0 ? max(26, hour.mg / top * 94) : 6)
                    Text(i % 3 == 0 ? hour.time : " ").font(StrandFont.style(.caption, weight: .semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize()
                        // Wider than its bar, so it must not push the bars apart.
                        .frame(width: 1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 122)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Caffeine wearing off")
        .accessibilityValue(left.filter { $0.mg > 0 }.map { "\($0.time): \(Int($0.mg.rounded())) mg" }.joined(separator: ", "))
    }
}
