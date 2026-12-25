import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Rhythm: the consent page and the scatter

/// Read first, switched on by hand, then turned on. The switch always starts off.
struct RhythmConsentPage: View {
    @Binding var checked: Bool
    let onAccept: () -> Void
    let onCancel: (() -> Void)?
    private static let hues: [NeoHue] = [.warm, .rest, .oxygen, .heart, .charge]

    var body: some View {
        ScreenScaffold(title: "Before you turn on Rhythm",
                       subtitle: "An experimental picture of your beat-to-beat timing. Please read these first.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                ForEach(Array(RhythmConsent.points.enumerated()), id: \.offset) { i, point in
                    HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space4) {
                        Text("\(i + 1)").font(NeoStyle.blockNumber).foregroundStyle(StrandPalette.textPrimary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                            Text(point.0).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            HealthWords(point.1.neoNamed, font: NeoStyle.body)
                        }
                    }
                    .neoBlock(Self.hues[i % Self.hues.count], radius: NeoStyle.readingRadius)
                    .accessibilityElement(children: .combine)
                }
                SettingsNote(String(localized: "This is a wellness visualization, not a screening test. It does not tell you to see a clinician and it names no condition. This is not legal or medical advice."))
                    .padding(.vertical, MovaMetrics.space2)
                VStack(spacing: MovaMetrics.space3) {
                    Toggle(isOn: $checked) {
                        Text("I understand this is an experimental wellness feature, not a medical device or a diagnosis.")
                            .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .tint(NeoHue.charge.strong)
                    Button("Turn on Rhythm", action: onAccept)
                        .buttonStyle(SettingsButtonStyle())
                        .disabled(!checked)
                        .keyboardShortcut(.defaultAction)
                    if let onCancel {
                        Button(action: onCancel) {
                            Text("Not now").font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SettingsPressStyle())
                    }
                }
                .neoBlock()
            }
        }
    }
}

/// Each beat interval against the next.
struct RhythmCloud: View {
    let points: [RhythmScreener.PoincarePoint]
    let spoken: String

    /// The same scale every night, 300 to 1500 ms. Zooming in would make a steady beat look varied.
    private static let scale = 300.0...1500.0

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Text("Next beat").font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
            Canvas { ctx, size in
                let side = min(size.width, size.height), inset: CGFloat = 28, plot = side - inset * 2
                let left = (size.width - side) / 2 + inset
                func place(_ x: Double, _ y: Double) -> CGPoint {
                    CGPoint(x: left + plot * NeoGraph.fraction(x, in: Self.scale),
                            y: side - inset - plot * NeoGraph.fraction(y, in: Self.scale))
                }
                var line = Path()
                line.move(to: place(300, 300))
                line.addLine(to: place(1500, 1500))
                ctx.stroke(line, with: .color(StrandPalette.surfaceRaised), style: .init(lineWidth: 56, lineCap: .round))
                var dots = Path()
                for p in points {
                    let c = place(p.x, p.y)
                    dots.addEllipse(in: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5))
                }
                ctx.fill(dots, with: .color(NeoHue.rest.strong.opacity(0.6)))
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityElement()
            .accessibilityLabel("Beat-to-beat scatter")
            .accessibilityValue(spoken)
            Text("This beat, longer to the right").font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
            HealthWords(String(localized: "Each dot pairs one heartbeat interval with the next. A tight line along the diagonal means a steady beat; a rounder, more spread-out cloud means the timing varied more."))
        }
        .neoBlock(.rest)
    }
}

/// One axis of the cloud as a bar, against the longer of the two.
struct RhythmAxis: View {
    let name: LocalizedStringKey
    let code: String
    let value: Double?
    let longest: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text(code).font(NeoStyle.name).foregroundStyle(StrandPalette.textSecondary)
                Spacer(minLength: 0)
                NeoNumber(value.map { String(format: "%.0f", $0) }, unit: "ms", font: NeoStyle.tileNumber)
            }
            GeometryReader { geo in
                if let value, longest > 0 {
                    Capsule().fill(color).frame(width: max(26, geo.size.width * value / longest))
                }
            }
            .frame(height: 26)
            .background(NeoStyle.track, in: Capsule())
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RhythmShare: View {
    let url: URL

    var body: some View {
        ShareLink(item: url) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .movaGlassIconDisc { Circle().fill(StrandPalette.surfaceRaised) }
                .contentShape(Circle())
        }
        .accessibilityLabel("Share")
    }
}
