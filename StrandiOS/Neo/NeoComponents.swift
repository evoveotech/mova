import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - MOVA screens: shared pieces

struct NeoButtonStyle: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.button)
            .foregroundStyle(filled ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
            .padding(.horizontal, MovaMetrics.space4)
            .frame(minHeight: NeoStyle.minHitTarget)
            .background(filled ? StrandPalette.textPrimary : StrandPalette.surfaceRaised, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// A character standing in its own little world. Everything but the character is a still picture.
struct CharacterScene: View {
    let character: NeoCharacter
    let pose: CharacterPose
    let mood: CharacterMood
    var height: CGFloat = 228
    var characterWidth: CGFloat = 240

    @State private var line: String?
    @State private var said = 0

    var body: some View {
        let scene = NeoStyle.scene(mood)
        ZStack(alignment: .bottom) {
            scene.sky
            if mood == .asleep { NightSky() } else {
                Circle().fill(NeoStyle.sun).frame(width: 40, height: 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(MovaMetrics.space6)
            }
            GeometryReader { geo in
                Ellipse().fill(scene.hill)
                    .frame(width: geo.size.width * 1.4, height: 160)
                    .offset(x: -geo.size.width * 0.2, y: height - 46)
            }
            CharacterView(character, pose: pose, mood: mood, onMoment: say)
                .frame(width: characterWidth)
                .padding(.bottom, 10)
            if let line {
                Text(line).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MovaMetrics.space3).padding(.vertical, MovaMetrics.space2)
                    .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: 124, alignment: .leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(MovaMetrics.space3)
                    .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .clipped()
        .animation(.easeInOut(duration: 0.5), value: mood)
        .animation(.spring(response: 0.32, dampingFraction: 0.68), value: line)
        .onChange(of: character) { _, _ in line = nil }
        .task(id: said) {
            guard line != nil else { return }
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { line = nil }
        }
    }

    /// The character answers in its own words, never the same line twice running.
    private func say(_ moment: CharacterMoment) {
        let hour = Calendar.current.component(.hour, from: Date())
        let lines = character.personality.lines(for: moment, hour: hour)
        line = lines.filter { $0 != line }.randomElement() ?? lines.first
        said += 1
        if moment != .hello { UIAccessibility.post(notification: .announcement, argument: line) }
    }
}

private struct NightSky: View {
    var body: some View {
        Canvas { ctx, size in
            for (x, y, r) in [(0.1, 30.0, 2.0), (0.7, 24, 2), (0.62, 58, 1.6), (0.94, 92, 2), (0.07, 92, 1.6)] {
                let box = CGRect(x: size.width * x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: box), with: .color(NeoStyle.star))
            }
            var moon = Path()
            let x = size.width - 52
            moon.move(to: CGPoint(x: x, y: 22))
            moon.addArc(center: CGPoint(x: x + 2, y: 44), radius: 22, startAngle: .degrees(-95),
                        endAngle: .degrees(27), clockwise: true)
            moon.addArc(center: CGPoint(x: x + 14, y: 36), radius: 18, startAngle: .degrees(70),
                        endAngle: .degrees(-130), clockwise: false)
            moon.closeSubpath()
            ctx.fill(moon, with: .color(NeoStyle.moon))
        }
        .accessibilityHidden(true)
    }
}

/// The More tab's way to the character picker.
struct YourCharacterCard: View {
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @State private var picking = false

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        Button { picking = true } label: {
            HStack(spacing: MovaMetrics.space3) {
                CharacterView(character, pose: .named(.steady, for: character), mood: .steady).frame(width: 96)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your character").font(NeoStyle.label).foregroundStyle(NeoStyle.onSceneSoft)
                    Text(character.displayName).font(NeoStyle.cardTitle).foregroundStyle(NeoStyle.onScene)
                }
                Spacer()
                Text("Change").font(NeoStyle.button).foregroundStyle(NeoStyle.onScene)
            }
            .padding(.horizontal, MovaMetrics.space4)
            .padding(.vertical, MovaMetrics.space3)
            .background(NeoStyle.scene(.steady).sky,
                        in: RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $picking) { CharacterPicker(current: character) }
    }
}

/// The chosen character, small, for screens with nothing to show yet.
struct NeoEmptyMark: View {
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        CharacterView(character, pose: .named(.steady, for: character), mood: .steady, lively: false)
            .frame(width: 84)
            .accessibilityHidden(true)
    }
}

enum NeoText {
    /// "7h 42m", the same wording the Sleep screen uses.
    static func duration(_ minutes: Double) -> String {
        let m = max(0, Int(minutes.rounded()))
        return m < 60 ? String(localized: "\(m)m") : String(localized: "\(m / 60)h \(m % 60)m")
    }

    static func chargeNote(_ charge: LiquidTodayView.ChargeDisplay) -> String {
        if let caption = charge.carriedCaption { return caption }
        guard case .scored(let pct) = charge else { return charge.stateLabel }
        return pct < 34 ? String(localized: "Low") : pct < 67 ? String(localized: "Medium") : String(localized: "High")
    }

    /// A learned baseline as "Usual 57", or nothing while it is still being learned.
    static func usual(_ baseline: BaselineState?) -> String? {
        guard let baseline, baseline.usable else { return nil }
        return String(localized: "Usual \(Int(baseline.baseline.rounded()))")
    }
}

/// The chosen character, small, standing on the newest bar of a `NeoPillars` graph:
/// `NeoPillars(bars, hue: .rest, height: 200, topperSize: NeoTopper.size(84)) { NeoTopper(mood: .asleep) }`
struct NeoTopper: View {
    let mood: CharacterMood
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    static func size(_ width: CGFloat) -> CGSize { CGSize(width: width, height: width * NeoCharacter.artboard.height / NeoCharacter.artboard.width) }

    var body: some View {
        CharacterView(.resolve(characterRaw), mood: mood).accessibilityHidden(true)
    }
}

/// A round 44-point icon button for page headers.
struct NeoIconButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .movaGlassIconDisc { Circle().fill(StrandPalette.surfaceRaised) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
