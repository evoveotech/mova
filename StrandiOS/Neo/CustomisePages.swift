import SwiftUI
import StrandDesign

// MARK: - MOVA Customise Today
//
// Two pages: the sections of Today, and the metrics and cards inside them. `TodayCustomizationSheet` owns
// the drafts and does the saving; this file only lays them out and edits them.

struct CustomisePages: View {
    /// `.today` is the sections page; anything else is the cards page, opened at that part.
    let destination: TodayCustomizationDestination
    @Binding var sections: EditableLayoutDraft<TodaySection>
    @Binding var metrics: EditableLayoutDraft<KeyMetric>
    @Binding var cards: EditableLayoutDraft<DashboardCard>
    @Binding var hosted: EditableLayoutDraft<HostedCard>
    @Binding var detailed: Bool
    @Binding var windowDays: Int
    let open: (TodayCustomizationDestination) -> Void
    let reset: (TodayCustomizationDestination) -> Void
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            if destination == .today {
                CustomiseSections(draft: $sections, metricCount: metrics.visible.count, cardCount: cards.visible.count,
                                  hostedCount: hosted.visible.count, open: { go($0) }, reset: { reset(.today) })
                    .transition(.move(edge: .leading).combined(with: .opacity))
            } else {
                CustomiseCards(start: destination, metrics: $metrics, cards: $cards, hosted: $hosted,
                               detailed: $detailed, windowDays: $windowDays, back: { go(.today) }, reset: reset)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }

    private func go(_ next: TodayCustomizationDestination) {
        withAnimation(.easeOut(duration: 0.22)) { open(next) }
    }

    private var header: some View {
        let title = Text(destination == .today ? "Customise Today" : "Metrics and cards")
            .font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
            .accessibilityAddTraits(.isHeader)
        let cancelButton = Button("Cancel", action: cancel).buttonStyle(NeoButtonStyle(filled: false))
        let saveButton = Button("Save", action: save).buttonStyle(NeoButtonStyle())
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: MovaMetrics.space2) {
                cancelButton
                title.lineLimit(1).frame(maxWidth: .infinity)
                saveButton
            }
            VStack(spacing: MovaMetrics.space2) {
                HStack { cancelButton; Spacer(minLength: 0); saveButton }
                title.multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, MovaMetrics.space4)
        .padding(.top, MovaMetrics.space5)
        .padding(.bottom, MovaMetrics.space3)
    }
}

// MARK: - Sections

private struct CustomiseSections: View {
    @Binding var draft: EditableLayoutDraft<TodaySection>
    let metricCount: Int
    let cardCount: Int
    let hostedCount: Int
    let open: (TodayCustomizationDestination) -> Void
    let reset: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                CustomiseIntro("Drag to reorder. Tap minus to hide something without deleting it.")
                NeoSectionTitle("Shown on Today", note: "\(draft.visible.count)")
                CustomiseReorderGrid(items: draft.visible, movable: draft.visible.count, spacing: 6,
                                     place: { draft.place($0, at: $1) }) { section, place, handle in
                    row(section, place: place, handle: handle)
                }
                NeoSectionTitle("Hidden", note: "\(draft.hidden.count)")
                if draft.hidden.isEmpty {
                    CustomiseFootnote("Nothing hidden")
                } else {
                    VStack(spacing: 6) {
                        ForEach(draft.hidden) { row($0, place: nil, handle: nil) }
                    }
                }
                CustomiseFootnote("Hidden items remain available here and can be restored at any time.")
                Button(action: { withAnimation(StrandMotion.interactive, reset) }) {
                    Text("Reset this layout").font(NeoStyle.button).foregroundStyle(NeoHue.heart.strong)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(StrandPalette.surfaceRaised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, MovaMetrics.space4)
            .padding(.bottom, MovaMetrics.space10)
        }
    }

    private func row(_ section: TodaySection, place: Int?, handle: CustomiseHandle?) -> some View {
        CustomiseSectionRow(
            section: section, note: note(section), handle: handle,
            canChange: handle == nil || draft.visible.count > 1,
            edit: editor(section).map { destination in { open(destination) } },
            toggle: {
                withAnimation(StrandMotion.interactive) {
                    if handle == nil { draft.show(section) } else { draft.hide(section) }
                }
            })
            .customiseMoves(place: place, count: draft.visible.count) { target in
                withAnimation(StrandMotion.interactive) { draft.place(section.id, at: target) }
            }
    }

    private func editor(_ section: TodaySection) -> TodayCustomizationDestination? {
        switch section {
        case .keyMetrics: return .keyMetrics
        case .yourCards:  return .yourCards
        case .addedCards: return .addedCards
        default:          return nil
        }
    }

    private func note(_ section: TodaySection) -> String? {
        switch section {
        case .liveSession: return String(localized: "Requires Live Sessions to be enabled in Settings.")
        case .keyMetrics:  return String(localized: "\(metricCount) shown")
        case .yourCards:   return String(localized: "\(cardCount) shown")
        case .addedCards:  return hostedCount == 0 ? String(localized: "None added yet") : String(localized: "\(hostedCount) added")
        default:           return nil
        }
    }
}

private struct CustomiseSectionRow: View {
    let section: TodaySection
    let note: String?
    /// nil for a hidden section, which has no place to be dragged to.
    let handle: CustomiseHandle?
    let canChange: Bool
    let edit: (() -> Void)?
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shown = handle != nil
        HStack(spacing: MovaMetrics.space2) {
            if let handle { handle.padding(.horizontal, -8) }
            if !typeSize.isAccessibilitySize {
                CustomiseSketch(section: section)
                    .frame(width: 48, height: 34)
                    .frame(width: 60, height: 48)
                    .background(shown ? StrandPalette.surfaceRaised : NeoStyle.track,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(section.title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                if let note {
                    Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let edit {
                Button(action: edit) {
                    Text("Edit").font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .frame(minHeight: NeoStyle.minHitTarget)
                        .background(shown ? StrandPalette.surfaceRaised : NeoStyle.track, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Edit \(section.title)"))
            }
            Button(action: toggle) {
                Image(systemName: shown ? "minus" : "plus").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(shown ? StrandPalette.textPrimary : .white)
                    .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                    .background(shown ? StrandPalette.surfaceRaised : NeoHue.charge.solid, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canChange)
            .opacity(canChange ? 1 : 0.4)
            .accessibilityLabel(shown ? String(localized: "Hide \(section.title)") : String(localized: "Show \(section.title)"))
        }
        .padding(.leading, shown ? MovaMetrics.space2 : MovaMetrics.space3)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 66, maxHeight: .infinity)
        .background(shown ? section.customiseHue.customisePale : StrandPalette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Metrics and cards

private struct CustomiseCards: View {
    let start: TodayCustomizationDestination
    @Binding var metrics: EditableLayoutDraft<KeyMetric>
    @Binding var cards: EditableLayoutDraft<DashboardCard>
    @Binding var hosted: EditableLayoutDraft<HostedCard>
    @Binding var detailed: Bool
    @Binding var windowDays: Int
    let back: () -> Void
    let reset: (TodayCustomizationDestination) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    Button(action: back) {
                        Label("Today sections", systemImage: "chevron.left").font(NeoStyle.button)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .padding(.horizontal, MovaMetrics.space1)
                            .frame(minHeight: NeoStyle.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Goes back and keeps your changes")
                    CustomiseIntro("Tap to show or hide. Drag to reorder. The number is its place on Today.")
                    keyMetrics
                    yourCards
                    addedCards
                }
                .padding(.horizontal, MovaMetrics.space4)
                .padding(.bottom, MovaMetrics.space10)
            }
            // Deferred: a scroll asked for before the first layout is ignored.
            .onAppear {
                guard start == .yourCards || start == .addedCards else { return }
                DispatchQueue.main.async { proxy.scrollTo(start, anchor: .top) }
            }
        }
        // The usual swipe in from the left edge, which a page without a system bar does not get for free.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { swipe in
            if swipe.startLocation.x < 24, swipe.translation.width > 80,
               swipe.translation.width > abs(swipe.translation.height) * 2 { back() }
        })
    }

    private func columns(_ usual: Int) -> Int {
        typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? min(2, usual) : usual
    }

    private var keyMetrics: some View {
        Group {
            NeoSectionTitle("Key Metrics", note: String(localized: "\(metrics.visible.count) shown"))
                .id(TodayCustomizationDestination.keyMetrics)
            CustomisePills(options: [(false, String(localized: "Today")), (true, String(localized: "Trends"))],
                           selection: detailed) { detailed = $0 }
            if detailed { trendWindow }
            CustomiseReorderGrid(items: metrics.visible + metrics.hidden, movable: metrics.visible.count,
                                 columns: columns(3), place: { metrics.place($0, at: $1) }) { metric, place, handle in
                CustomiseTile(title: metric.title, note: nil, hue: metric.customiseHue, place: place,
                              canHide: metrics.visible.count > 1, handle: handle) {
                    if place == nil { metrics.show(metric) } else { metrics.hide(metric) }
                }
                .customiseMoves(place: place, count: metrics.visible.count) { target in
                    withAnimation(StrandMotion.interactive) { metrics.place(metric.id, at: target) }
                }
            }
            CustomiseResetButton { reset(.keyMetrics) }
        }
    }

    private var trendWindow: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space2))
        return layout {
            Text("Show").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .padding(.leading, MovaMetrics.space4)
                .accessibilityLabel("Trend window")
            CustomisePills(options: [(7, String(localized: "1 week")), (14, String(localized: "2 weeks")),
                                     (30, String(localized: "1 month"))],
                           selection: windowDays, track: .clear) { windowDays = $0 }
        }
        .padding(.vertical, 4)
        .background(StrandPalette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
    }

    private var yourCards: some View {
        Group {
            NeoSectionTitle("Your cards", note: String(localized: "\(cards.visible.count) shown"))
                .id(TodayCustomizationDestination.yourCards)
            CustomiseReorderGrid(items: cards.visible + cards.hidden, movable: cards.visible.count,
                                 columns: columns(2), place: { cards.place($0, at: $1) }) { card, place, handle in
                CustomiseTile(title: card.title, note: card.customiseNote, hue: card.customiseHue, place: place,
                              canHide: cards.visible.count > 1, handle: handle) {
                    if place == nil { cards.show(card) } else { cards.hide(card) }
                }
                .customiseMoves(place: place, count: cards.visible.count) { target in
                    withAnimation(StrandMotion.interactive) { cards.place(card.id, at: target) }
                }
            }
            CustomiseResetButton { reset(.yourCards) }
        }
    }

    private var addedCards: some View {
        Group {
            NeoSectionTitle("Added cards", note: hosted.visible.isEmpty ? String(localized: "None added yet")
                              : String(localized: "\(hosted.visible.count) added"))
                .id(TodayCustomizationDestination.addedCards)
            if !hosted.visible.isEmpty {
                CustomiseReorderGrid(items: hosted.visible, movable: hosted.visible.count, columns: columns(2),
                                     place: { hosted.place($0, at: $1) }) { card, place, handle in
                    CustomiseTile(title: card.title, note: String(localized: "From \(card.origin)"),
                                  hue: card.customiseHue, place: place, canHide: true, handle: handle) { remove(card) }
                        .customiseMoves(place: place, count: hosted.visible.count) { target in
                            withAnimation(StrandMotion.interactive) { hosted.place(card.id, at: target) }
                        }
                }
            }
            ForEach(available, id: \.origin) { group in
                VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                    Text("From \(group.origin)").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    CustomiseFlow { ForEach(group.cards) { addChip($0) } }
                }
                .neoBlock(radius: NeoStyle.readingRadius, padding: 14)
            }
            CustomiseResetButton { reset(.addedCards) }
        }
    }

    private func addChip(_ card: HostedCard) -> some View {
        Button { withAnimation(StrandMotion.interactive) { hosted.show(card) } } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(NeoStyle.label)
                Text(card.title).font(NeoStyle.button).multilineTextAlignment(.leading)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.leading, MovaMetrics.space3)
            .padding(.trailing, MovaMetrics.space4)
            .padding(.vertical, 6)
            .frame(minHeight: NeoStyle.minHitTarget)
            .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: NeoStyle.tileRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Show \(card.title)"))
    }

    /// Cards not on Today yet, by the tab they come from, in the order the draft holds them.
    private var available: [(origin: String, cards: [HostedCard])] {
        hosted.hidden.reduce(into: []) { groups, card in
            if let i = groups.firstIndex(where: { $0.origin == card.origin }) { groups[i].cards.append(card) }
            else { groups.append((card.origin, [card])) }
        }
    }

    /// Added cards are opt-in, so unlike the other lists this one may end up empty, which `hide` refuses.
    private func remove(_ card: HostedCard) {
        guard let index = hosted.visible.firstIndex(of: card) else { return }
        hosted.hidden.append(hosted.visible.remove(at: index))
    }
}

/// One metric or card. Numbered and coloured when it is on Today, grey with a plus when it is not.
private struct CustomiseTile: View {
    let title: String
    let note: String?
    let hue: NeoHue
    /// Its place on Today, from 0, or nil when hidden.
    let place: Int?
    let canHide: Bool
    let handle: CustomiseHandle
    let toggle: () -> Void

    @ScaledMetric(relativeTo: .footnote) private var badge: CGFloat = 26

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NeoStyle.tileRadius, style: .continuous)
        Button { withAnimation(StrandMotion.interactive, toggle) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let place {
                        Text("\(place + 1)").font(.system(.footnote, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Image(systemName: "plus").font(.system(.footnote, weight: .bold))
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                .frame(width: badge, height: badge)
                .background(place == nil ? StrandPalette.surfaceRaised : hue.solid, in: Circle())
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                    if let note {
                        Text(note).font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, MovaMetrics.space3)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: note == nil ? 78 : 86, maxHeight: .infinity, alignment: .topLeading)
            .background(place == nil ? NeoStyle.track : hue.pale, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(place != nil && !canHide)
        .overlay(alignment: .topTrailing) { if place != nil { handle } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(note.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(place.map { Text("Shown, place \($0 + 1)") } ?? Text("Hidden"))
        .accessibilityHint(place == nil ? Text("Shows it on Today") : canHide ? Text("Hides it from Today")
                           : Text("The last one shown cannot be hidden"))
    }
}

// MARK: - Small pieces

private struct CustomiseIntro: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MovaMetrics.space1)
    }
}

private struct CustomiseFootnote: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }
}

private struct CustomiseResetButton: View {
    let action: () -> Void

    var body: some View {
        Button { withAnimation(StrandMotion.interactive, action) } label: {
            Text("Reset this layout").font(NeoStyle.button).foregroundStyle(NeoHue.heart.strong)
                .padding(.horizontal, MovaMetrics.space4)
                .frame(minHeight: NeoStyle.minHitTarget)
                .background(StrandPalette.surfaceRaised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// A tiny picture of what a section looks like on Today, on a 48 by 34 board.
private struct CustomiseSketch: View {
    let section: TodaySection

    var body: some View {
        Canvas { ctx, _ in
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color, _ r: CGFloat = 4) {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(color))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
            }
            switch section {
            case .hero:
                for (i, hue) in [NeoHue.charge, .effort, .rest].enumerated() { bar(CGFloat(i) * 17, 5, 14, 24, hue.strong) }
            case .liveSession:
                bar(0, 9, 48, 16, StrandPalette.textPrimary, 8)
            case .synthesis:
                for (i, w) in [CGFloat(48), 40, 28].enumerated() { bar(0, 5 + CGFloat(i) * 9, w, 6, NeoHue.charge.mid, 3) }
            case .keyMetrics:
                for i in 0..<4 { bar(CGFloat(i % 2) * 26, CGFloat(i / 2) * 19, 22, 15, NeoHue.breath.mid) }
            case .workouts:
                for (y, w) in [(CGFloat(8), CGFloat(30)), (26, 24)] {
                    dot(7, y, 7, NeoHue.effort.strong)
                    bar(18, y - 4, w, 8, NeoHue.effort.mid)
                }
            case .heartRate:
                for (i, h) in [CGFloat(10), 14, 8, 20, 30, 18, 12].enumerated() {
                    bar(CGFloat(i) * 7, 32 - h, 5, h, i == 4 ? NeoHue.heart.strong : NeoHue.heart.mid, 2.5)
                }
            case .recoveryVitals:
                for (y, w, color) in [(CGFloat(5), CGFloat(34), NeoHue.oxygen.strong), (21, 22, NeoHue.oxygen.mid)] {
                    bar(0, y, 48, 7, NeoStyle.track, 3.5)
                    bar(0, y, w, 7, color, 3.5)
                }
            case .yourCards:
                bar(0, 2, 48, 13, NeoHue.charge.mid)
                bar(0, 19, 48, 13, NeoHue.charge.mid)
            case .menstrualCycle:
                ctx.stroke(Path(ellipseIn: CGRect(x: 12, y: 5, width: 24, height: 24)),
                           with: .color(NeoHue.heart.mid), lineWidth: 7)
                dot(24, 5, 4.5, NeoHue.heart.strong)
            case .journal:
                for i in 0..<4 { dot(6 + CGFloat(i) * 12, 17, 5, i == 2 ? NeoHue.warm.mid : NeoHue.warm.strong) }
            case .addedCards:
                bar(0, 5, 26, 24, NeoHue.rest.mid)
                bar(36, 9, 4, 16, NeoHue.rest.strong, 2)
                bar(30, 15, 16, 4, NeoHue.rest.strong, 2)
            }
        }
    }
}

// MARK: - Colours and short notes

private extension NeoHue {
    /// `.plain` here means "no colour of its own", which on these pages is the grey block, not the white one.
    var customisePale: Color { self == .plain ? NeoStyle.track : pale }
}

private extension TodaySection {
    var customiseHue: NeoHue {
        switch self {
        case .hero, .synthesis, .yourCards: return .charge
        case .liveSession: return .plain
        case .keyMetrics: return .breath
        case .workouts: return .effort
        case .heartRate, .menstrualCycle: return .heart
        case .recoveryVitals: return .oxygen
        case .journal: return .warm
        case .addedCards: return .rest
        }
    }
}

private extension KeyMetric {
    var customiseHue: NeoHue {
        switch self {
        case .charge, .hrv: return .charge
        case .effort, .steps, .calories, .netEnergy: return .effort
        case .rest: return .rest
        case .restingHr: return .heart
        case .bloodOxygen, .weight: return .oxygen
        case .respiratory: return .breath
        case .skinTemp: return .warm
        }
    }
}

private extension DashboardCard {
    var customiseHue: NeoHue {
        switch self {
        case .stress, .skinTemp: return .warm
        case .fitnessAge, .vo2max, .hrv, .coupled: return .charge
        case .vitality, .respiratory: return .breath
        case .restingHr: return .heart
        case .steps, .stepsAverage30, .calories: return .effort
        case .bloodOxygen, .hydration: return .oxygen
        case .sleep, .coach: return .rest
        }
    }

    /// The card's own note, or a shorter one where that would not fit a tile.
    var customiseNote: String {
        switch self {
        case .stepsAverage30: return String(localized: "Rolling average")
        case .coupled: return String(localized: "Recovery, strain and sleep")
        case .coach: return String(localized: "Ask about your numbers")
        default: return subtitle
        }
    }
}

private extension HostedCard {
    var customiseHue: NeoHue {
        switch self {
        case .stressToday: return .warm
        case .trendHRV: return .charge
        case .trendRestingHR: return .heart
        case .trendEffort: return .effort
        default: return .rest
        }
    }
}
