import SwiftUI
import StrandDesign

// MARK: - Lift pages: shared pieces
//
// Everything here is drawn from values handed in. The session itself lives in `LiftSessionController`, and
// the pages decide what a number means.

// MARK: Page

/// A Lift sheet: its large title, one quiet line, and its blocks.
struct LiftPage<Content: View>: View {
    let title: Text
    var subtitle: Text?
    /// For sheets with no Cancel of their own.
    var closes = false
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(alignment: .top, spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                        title.font(NeoStyle.screenTitle).foregroundStyle(StrandPalette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        if let subtitle {
                            subtitle.font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if closes { NeoIconButton(symbol: "xmark", label: "Close") { dismiss() } }
                }
                .padding(.horizontal, MovaMetrics.space1)
                content()
            }
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .padding(.top, MovaMetrics.space8)
            .padding(.bottom, MovaMetrics.space10)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

// MARK: Words

/// Explanatory text inside a block.
struct LiftCaption: View {
    let text: Text
    init(_ text: LocalizedStringKey) { self.text = Text(text) }
    init(verbatim text: String) { self.text = Text(verbatim: text) }

    var body: some View {
        text.font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The reminder that lifting never feeds Effort.
struct LiftHeartNote: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "heart").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 44, height: 44)
                .background(NeoStyle.trackOnHue, in: Circle())
                .accessibilityHidden(true)
            LiftCaption(text)
        }
        .neoBlock(.heart)
        .accessibilityElement(children: .combine)
    }
}

/// A short word on its own small capsule.
struct LiftTag: View {
    let text: Text
    var fill: Color = NeoStyle.track
    var ink: Color = StrandPalette.textPrimary

    var body: some View {
        text.font(NeoStyle.label.weight(.bold)).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, MovaMetrics.space3).padding(.vertical, 6)
            .background(fill, in: Capsule())
    }
}

// MARK: Buttons

struct LiftButtonStyle: ButtonStyle {
    /// `ink` and `paper` keep their colours in dark mode, for buttons on a solid block.
    enum Kind { case dark, light, grey, ink, paper }
    var kind: Kind = .dark
    var height: CGFloat = 50
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.cardTitle)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .foregroundStyle(words)
            .padding(.horizontal, MovaMetrics.space3)
            .padding(.vertical, MovaMetrics.space1)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: RoundedRectangle(cornerRadius: height / 2, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
            .opacity(!isEnabled ? MovaButtonMetrics.disabledOpacity : configuration.isPressed ? 0.75 : 1)
    }

    private var fill: Color {
        switch kind {
        case .dark:  return StrandPalette.textPrimary
        case .light: return StrandPalette.surfaceRaised
        case .grey:  return StrandPalette.surfaceBase
        case .ink:   return NeoStyle.onScene
        case .paper: return .white
        }
    }

    private var words: Color {
        switch kind {
        case .dark:         return StrandPalette.surfaceRaised
        case .light, .grey: return StrandPalette.textPrimary
        case .ink:          return .white
        case .paper:        return NeoStyle.onScene
        }
    }
}

/// The way out that throws something away.
struct LiftDeleteButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label(title, systemImage: "trash").font(NeoStyle.cardTitle)
                .foregroundStyle(NeoHue.heart.strong)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Buttons side by side, stacked when the text is large.
struct LiftButtonPair<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: MovaMetrics.rowSpacing))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.rowSpacing))
        layout { content() }
    }
}

/// Two answers to one question. Nothing is chosen until the wearer chooses.
struct LiftChoice<Value: Hashable>: View {
    let label: LocalizedStringKey
    let options: [(Value, LocalizedStringKey)]
    @Binding var selection: Value?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options, id: \.0) { value, name in
                let on = value == selection
                Button { selection = value } label: {
                    Text(name).font(NeoStyle.button).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .padding(.horizontal, MovaMetrics.space2)
                        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                        .background(on ? StrandPalette.textPrimary : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(MovaMetrics.space1)
        .background(StrandPalette.surfaceBase, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }
}

// MARK: Fields

/// A named field in a form. The whole box takes the tap, not just the line of text.
struct LiftField<Content: View>: View {
    let label: LocalizedStringKey
    let onTap: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            content()
                .textFieldStyle(.plain)
                .foregroundStyle(StrandPalette.textPrimary)
                .accessibilityLabel(Text(label))
                .padding(.horizontal, 14)
                .padding(.vertical, MovaMetrics.space2)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(StrandPalette.surfaceBase, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { liftFocus(onTap) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The page puts the keyboard away on any tap outside a text field, and the padding round a field counts as
/// outside. Asking for focus a moment later lets the tap that landed there win.
private func liftFocus(_ ask: @escaping () -> Void) {
    Task { @MainActor in ask() }
}

// MARK: Sets

enum LiftSetTone { case pending, done, working }

/// One number of one set. Grey is the plan or last time; ink is what was typed.
struct LiftNumberCell<Field: Hashable>: View {
    let heading: LocalizedStringKey
    let spoken: String
    let ghost: String
    @Binding var text: String
    let focus: FocusState<Field?>.Binding
    let field: Field
    var tone: LiftSetTone = .pending
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 2) {
            // The headings above the table give way to one per number once the text is large.
            if textSize.isAccessibilitySize {
                Text(heading).font(NeoStyle.note).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(tone == .working ? Color.white : StrandPalette.textSecondary)
                    .accessibilityHidden(true)
            }
            TextField(spoken, text: $text,
                      prompt: Text(ghost).font(NeoStyle.rowNumber.weight(.semibold)).foregroundColor(ghostInk))
                .textFieldStyle(.plain)
                .font(NeoStyle.rowNumber)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .foregroundStyle(tone == .working ? NeoStyle.onScene : StrandPalette.textPrimary)
                .numericKeyboard()
                .focused(focus, equals: field)
                .accessibilityLabel(spoken)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                .background(fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay {
                    if focus.wrappedValue == field {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(tone == .working ? NeoStyle.onScene : NeoHue.effort.strong, lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { liftFocus { focus.wrappedValue = field } }
        }
    }

    private var ghostInk: Color {
        tone == .working ? NeoStyle.onSceneSoft.opacity(0.75) : StrandPalette.textSecondary
    }

    private var fill: Color {
        switch tone {
        case .pending: return StrandPalette.surfaceBase
        case .done:    return NeoHue.effort.pale
        case .working: return .white
        }
    }
}

/// The names over the columns of a set table.
struct LiftSetHeads: View {
    let weight: LocalizedStringKey
    var ticks = true
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if !textSize.isAccessibilitySize {
            HStack(spacing: 6) {
                Text("Set").frame(width: 44)
                Text(weight).frame(maxWidth: .infinity)
                Text("Reps").frame(maxWidth: .infinity)
                Text("RPE").frame(maxWidth: .infinity)
                if ticks { Color.clear.frame(width: 44, height: 1) }
            }
            .font(NeoStyle.label)
            .foregroundStyle(StrandPalette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

/// One set: its number, which is also the warm-up switch, three figures, and whatever ends the row.
struct LiftSetLine<Cells: View, Mark: View>: View {
    let number: Int
    let warmup: Bool
    var tone: LiftSetTone = .pending
    let onNumber: () -> Void
    @ViewBuilder let cells: () -> Cells
    @ViewBuilder let mark: () -> Mark
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                VStack(spacing: 6) {
                    HStack { numberButton; Spacer(minLength: 0); mark() }
                    HStack(spacing: 6) { cells() }
                }
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 6) { numberButton; cells(); mark() }
            }
        }
        .background {
            if tone == .working {
                RoundedRectangle(cornerRadius: 19, style: .continuous).fill(NeoHue.effort.solid).padding(-4)
            }
        }
    }

    private var numberButton: some View {
        Button(action: onNumber) {
            Text(warmup ? String(localized: "W") : "\(number)")
                .font(NeoStyle.rowNumber).monospacedDigit()
                .foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(minWidth: 44, minHeight: 44)
                .background(warmup ? NeoHue.warm.pale : Color.clear,
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(warmup
                            ? String(localized: "Warm-up set — tap to make it a working set")
                            : String(localized: "Set \(number) — tap to mark it a warm-up"))
    }

    private var ink: Color {
        if warmup { return StrandPalette.textPrimary }
        switch tone {
        case .pending: return StrandPalette.textSecondary
        case .done:    return StrandPalette.textPrimary
        case .working: return .white
        }
    }
}

/// The tick at the end of a set: filled once it is done, and a tap starts or redoes the set.
struct LiftTick: View {
    let tone: LiftSetTone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if tone == .done {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(NeoStyle.trackOnHue)
                        .frame(width: 34, height: 34)
                        .background(NeoHue.effort.strong, in: Circle())
                } else {
                    Circle().strokeBorder(tone == .working ? Color.white : NeoHue.plain.mid, lineWidth: 3)
                        .frame(width: 34, height: 34)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tone == .done ? String(localized: "Redo this set") : String(localized: "Start this set"))
    }
}

/// One more set, or one fewer, at the end of an exercise.
struct LiftSetCount: View {
    let exercise: String
    let canAdd: Bool
    let canRemove: Bool
    let add: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack {
            Button(action: add) {
                Label("Add set", systemImage: "plus").font(NeoStyle.name)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, MovaMetrics.rowSpacing)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .disabled(!canAdd)
            .opacity(canAdd ? 1 : 0.35)
            .accessibilityLabel(String(localized: "Add a set to \(exercise)"))

            // Dimmed rather than gone, so it does not look like a control that broke.
            Button(action: remove) {
                Image(systemName: "minus").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .disabled(!canRemove)
            .opacity(canRemove ? 1 : 0.35)
            .accessibilityLabel(String(localized: "Remove the last set from \(exercise)"))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Effort, 1 to 10

/// How hard the whole session was: ten bars to tap, half points either side, and the number itself to type.
/// It works on the text the page saves, so a value nobody touches is never rewritten.
struct LiftEffortPicker<NumberField: View>: View {
    @Binding var text: String
    @ViewBuilder let field: () -> NumberField

    private var value: Double? { LiftFormat.number(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(alignment: .center, spacing: MovaMetrics.space3) {
                Text("How hard was the whole session?").font(NeoStyle.name)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                field()
                    .textFieldStyle(.plain)
                    .font(NeoStyle.blockNumber).monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.trailing)
                    .minimumScaleFactor(0.5)
                    .numericKeyboard()
                    .accessibilityLabel(Text("How hard was the whole session? (1–10)"))
                    .frame(width: 104)
                    .frame(minHeight: NeoStyle.minHitTarget)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(1...10, id: \.self) { bar($0) }
            }
            HStack(spacing: MovaMetrics.space2) {
                Text("Half a point").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityHidden(true)
                step("minus", label: "Half a point lower", to: value.map { max(1, ($0 * 2).rounded(.up) / 2 - 0.5) })
                step("plus", label: "Half a point higher", to: value.map { min(10, ($0 * 2).rounded(.down) / 2 + 0.5) })
                Spacer(minLength: 0)
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Text("Clear").font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                            .padding(.horizontal, MovaMetrics.space2)
                            .frame(minHeight: NeoStyle.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func bar(_ number: Int) -> some View {
        let whole = Int((value ?? 0).rounded(.down)), here = number == whole
        // A half point shows as the next bar partly filled.
        let part = number == whole + 1 ? (value ?? 0) - Double(whole) : 0
        let height = 44 + CGFloat(number) * 7
        return Button { text = "\(number)" } label: {
            Text("\(number)").font(NeoStyle.name.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(here ? NeoStyle.trackOnHue : StrandPalette.textPrimary)
                .padding(.bottom, MovaMetrics.space3)
                .frame(maxWidth: .infinity)
                .frame(height: height, alignment: .bottom)
                .background(alignment: .bottom) {
                    if part > 0 { NeoHue.effort.mid.frame(height: height * part) }
                }
                .background(here ? NeoHue.effort.strong : number < whole ? NeoHue.effort.mid : NeoStyle.trackOnHue)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(number)"))
        .accessibilityAddTraits(value == Double(number) ? .isSelected : [])
    }

    private func step(_ symbol: String, label: LocalizedStringKey, to next: Double?) -> some View {
        let works = next != nil && next != value
        return Button { if let next { text = LiftFormat.trim(next) } } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .background(NeoStyle.trackOnHue, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!works)
        .opacity(works ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

// MARK: Graphs

/// A block per set, with the character on the last one done.
struct LiftProgressTrack: View {
    let done: Int
    let total: Int

    private static let figure = NeoTopper.size(100)
    private static let block: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            let n = max(1, total), gap: CGFloat = n <= 14 ? 5 : n <= 36 ? 3 : 1
            let bar = max(1, (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            let middle = CGFloat(max(0, min(done, n) - 1)) * (bar + gap) + bar / 2
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    for i in 0..<n {
                        let rect = CGRect(x: CGFloat(i) * (bar + gap), y: size.height - Self.block, width: bar, height: Self.block)
                        let here = i == done - 1
                        ctx.fill(Path(roundedRect: rect, cornerRadius: min(12, bar / 2), style: .continuous),
                                 with: .color(here ? NeoHue.effort.strong : i < done ? NeoHue.effort.mid : NeoStyle.track))
                        guard bar >= 20, here || i == n - 1 else { continue }
                        ctx.draw(Text(verbatim: "\(i + 1)").font(.system(size: 14, weight: .semibold))
                            .foregroundColor(here ? NeoStyle.trackOnHue : StrandPalette.textSecondary),
                                 at: CGPoint(x: rect.midX, y: rect.midY))
                    }
                }
                NeoTopper(mood: .train)
                    .frame(width: Self.figure.width, height: Self.figure.height)
                    .offset(x: min(geo.size.width - Self.figure.width + 8, max(-8, middle - Self.figure.width / 2)), y: 3)
                    .animation(.easeOut(duration: 0.3), value: done)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: Self.figure.height + Self.block + 2)
        .accessibilityHidden(true)
    }
}

/// One muscle's sets as plates on a bar: a whole plate for a set, a small one for a half.
struct LiftPlates: View {
    let name: String
    let sets: Double
    /// Plates the bar has room for. The same for every muscle in a block, so they can be compared.
    let slots: Int
    /// Sets a week the black tick stands for, or nil for no tick.
    var floor: Double?
    let spoken: String
    var note: String?
    @ScaledMetric(relativeTo: .subheadline) private var nameWidth: CGFloat = 98

    static func slots(for sets: [Double]) -> Int { min(20, max(8, Int((sets.max() ?? 0).rounded(.up)))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MovaMetrics.space2) {
                Text(name).font(NeoStyle.name).lineLimit(2).minimumScaleFactor(0.7)
                    .frame(width: min(nameWidth, 150), alignment: .leading)
                Canvas { ctx, size in draw(&ctx, size) }.frame(height: 34)
                Text(LiftFormat.trim(sets)).font(NeoStyle.rowNumber).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: 40, alignment: .trailing)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(minHeight: 38)
            if let note { LiftCaption(verbatim: note) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let step = size.width / (CGFloat(slots) + 0.5), wide = step * 0.8, middle = size.height / 2
        let before = floor.map { Int($0.rounded(.up)) } ?? .max
        func left(_ i: Int) -> CGFloat { CGFloat(i) * step + (i >= before ? step / 2 : 0) }
        ctx.fill(Path(roundedRect: CGRect(x: 0, y: middle - 3, width: size.width, height: 6), cornerRadius: 3),
                 with: .color(NeoStyle.track))
        let color = floor.map { sets >= $0 } ?? true ? NeoHue.effort.strong : NeoHue.effort.mid
        let whole = Int(sets.rounded(.down)), part = sets - Double(whole)
        for i in 0..<min(whole, slots) {
            let rect = CGRect(x: left(i), y: middle - 14, width: wide, height: 28)
            ctx.fill(Path(roundedRect: rect, cornerRadius: min(7, wide / 2), style: .continuous), with: .color(color))
        }
        if part > 0.01, whole < slots {
            let rect = CGRect(x: left(whole), y: middle - 7, width: wide, height: 14)
            ctx.fill(Path(roundedRect: rect, cornerRadius: min(7, wide / 2), style: .continuous), with: .color(color))
        }
        if before <= slots {
            let x = CGFloat(before) * step + (step / 2 - (step - wide)) / 2 - 1.75
            ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 3.5, height: size.height), cornerRadius: 1.75),
                     with: .color(StrandPalette.textPrimary))
        }
    }
}

/// The barbell on the program to run next. Drawn on a solid block, so its colours are fixed.
struct LiftBarbell: View {
    var body: some View {
        ZStack {
            Capsule().fill(.white).frame(width: 150, height: 8)
            HStack(spacing: 3) {
                Capsule().fill(.white.opacity(0.75)).frame(width: 12, height: 32)
                Capsule().fill(.white).frame(width: 16, height: 56)
                Spacer(minLength: 0)
                Capsule().fill(.white).frame(width: 16, height: 56)
                Capsule().fill(.white.opacity(0.75)).frame(width: 12, height: 32)
            }
            .padding(.horizontal, 14)
        }
        .frame(width: 150, height: 64)
        .accessibilityHidden(true)
    }
}
