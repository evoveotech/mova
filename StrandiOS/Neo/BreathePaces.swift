import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - Paces: their rhythm drawn as a bar, the tiles to pick one, and the page with the rest

extension BreathProtocol {
    /// The five shown on the Breathe page itself. Everything else in the catalog is on "More paces".
    private static let front = ["relax_4_6", "coherence_5_5", "box_4_4_4_4", "deep_4_2_6", "coherent_6_6"]

    static var frontPaces: [BreathProtocol] { front.compactMap { BreathProtocolCatalog.protocolById($0) } }
    static var morePaces: [BreathProtocol] {
        BreathProtocolCatalog.pickerProtocols.filter { !front.contains($0.id) }
    }

    var shownTitle: String { Self.shown(title) }
    var shownSubtitle: String { Self.shown(subtitle) }
    var shownCaution: String? { caution.map(Self.shown) }

    static func shown(_ text: String) -> String { String(localized: String.LocalizationValue(text)) }
}

/// One breath as a bar: thick for in and out, thin for a hold, each as long as it lasts.
/// `current` marks the step under way, for the still version of the page.
struct BreatheBeat: View {
    let stages: [BreathStage]
    var current: Int?
    var height: CGFloat = 16

    var body: some View {
        Canvas { ctx, size in
            let total = CGFloat(stages.map(\.durationMs).reduce(0, +))
            guard total > 0 else { return }
            let gap: CGFloat = 3, room = size.width - gap * CGFloat(stages.count - 1)
            var x: CGFloat = 0
            for (i, stage) in stages.enumerated() {
                let wide = max(4, room * CGFloat(stage.durationMs) / total)
                let tall = stage.type == .hold ? size.height * 0.4 : size.height
                let box = CGRect(x: x, y: (size.height - tall) / 2, width: min(wide, size.width - x), height: tall)
                ctx.fill(Path(roundedRect: box, cornerRadius: min(tall, box.width) / 2),
                         with: .color(Self.color(stage.type).opacity(current == nil || current == i ? 1 : 0.3)))
                x += wide + gap
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text(Self.spoken(stages)))
    }

    static func color(_ phase: BreathPhase) -> Color {
        switch phase {
        case .inhale:          return NeoHue.rest.strong
        case .exhale:          return NeoHue.rest.mid
        case .hold, .textOnly: return NeoHue.warm.mid
        }
    }

    /// "In 4, hold 2, out 6 seconds."
    static func spoken(_ stages: [BreathStage]) -> String {
        guard !stages.isEmpty else { return "" }
        let parts = stages.map { stage -> String in
            let n = (Double(stage.durationMs) / 1000).formatted(.number.precision(.fractionLength(0...1)))
            switch stage.type {
            case .inhale:          return String(localized: "in \(n)")
            case .exhale:          return String(localized: "out \(n)")
            case .hold, .textOnly: return String(localized: "hold \(n)")
            }
        }
        return String(localized: "Seconds: \(parts.joined(separator: ", ")).")
    }
}

struct BreatheBeatKey: View {
    var body: some View {
        NeoKey([.init(String(localized: "In"), NeoHue.rest.strong),
                  .init(String(localized: "Hold"), NeoHue.warm.mid),
                  .init(String(localized: "Out"), NeoHue.rest.mid)])
            .padding(.horizontal, MovaMetrics.space1)
    }
}

private struct BreatheTick: View {
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(NeoHue.rest.solid, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One pace to pick.
struct BreathePaceTile: View {
    let title: String
    let note: String
    let stages: [BreathStage]
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    if on { BreatheTick() }
                }
                Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: MovaMetrics.space3)
                BreatheBeat(stages: stages)
            }
            .frame(maxWidth: .infinity, minHeight: 90, maxHeight: .infinity, alignment: .topLeading)
            .neoBlock(on ? .rest : .plain, radius: NeoStyle.factRadius, padding: 14)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// Two tiles a row, each pair the same height.
struct BreatheTileGrid<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    @ViewBuilder let tile: (Item) -> Tile
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let across = size.isAccessibilitySize ? 1 : 2
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: items.count, by: across)), id: \.self) { start in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(items[start..<min(start + across, items.count)]) { tile($0) }
                    if start + across > items.count { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The front paces, the wearer's own locked one, and the way to the rest.
struct BreathePacePicker: View, Equatable {
    /// The catalog id picked, or nil while the locked resonance pace is.
    let selected: String?
    let lockedBpm: Double?
    let lockedStages: [BreathStage]
    let pick: (String?) -> Void
    let openMore: () -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.selected == b.selected && a.lockedBpm == b.lockedBpm && a.lockedStages == b.lockedStages
    }

    private struct Item: Identifiable {
        let id: String
        let pace: BreathProtocol?
    }

    var body: some View {
        let items = BreathProtocol.frontPaces.map { Item(id: $0.id, pace: $0) }
            + (lockedBpm == nil ? [] : [Item(id: "resonance", pace: nil)])
        let more = BreathProtocol.morePaces
        let other = more.first { $0.id == selected }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Pick a pace")
            BreatheTileGrid(items: items) { item in
                if let pace = item.pace {
                    BreathePaceTile(title: pace.shownTitle, note: pace.shownSubtitle, stages: pace.stages,
                                    on: selected == pace.id) { pick(pace.id) }
                } else if let lockedBpm {
                    BreathePaceTile(title: String(localized: "Resonance"),
                                    note: String(localized: "Your locked pace · \(String(format: "%.1f", lockedBpm)) br/min"),
                                    stages: lockedStages, on: selected == nil) { pick(nil) }
                }
            }
            BreatheBeatKey()
            Button(action: openMore) {
                HStack(spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(more.count) more paces").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Group {
                            if let other { Text("Picked: \(other.shownTitle)") } else { Text("Gentle, stronger and guided") }
                        }
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if other != nil { BreatheTick() }
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .bold))
                        .foregroundStyle(StrandPalette.textPrimary).accessibilityHidden(true)
                }
                .frame(minHeight: 36)
                .neoBlock(other == nil ? .plain : .rest, radius: NeoStyle.cardRadius, padding: 12)
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }
}

// MARK: - More paces

/// Every other pace in the catalog. A pace with a warning always shows it in full, right where it is picked.
struct BreathePacesPage: View {
    let selected: String?
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let more = BreathProtocol.morePaces
        BreathePage(color: nil) {
            BreatheHeader(title: "More paces", alwaysBack: true)
        } rest: {
            BreatheBeatKey()
            NeoSectionTitle("Gentle")
            BreatheTileGrid(items: more.filter { $0.mode != .guided && $0.caution == nil }) { pace in
                BreathePaceTile(title: pace.shownTitle, note: pace.shownSubtitle, stages: pace.stages,
                                on: pace.id == selected) { choose(pace) }
            }
            NeoSectionTitle("Stronger", note: String(localized: "Read the note first"))
            rows(more.filter { $0.mode != .guided && $0.caution != nil })
            NeoSectionTitle("Guided", note: String(localized: "No set rhythm"))
            rows(more.filter { $0.mode == .guided })
            BreatheNote("Estimate only — not medical advice. Stop if you feel unwell.", font: NeoStyle.body)
        }
    }

    private func rows(_ paces: [BreathProtocol]) -> some View {
        VStack(spacing: MovaMetrics.space2) {
            ForEach(paces) { pace in
                BreatheCautionRow(pace: pace, on: pace.id == selected) { choose(pace) }
            }
        }
    }

    private func choose(_ pace: BreathProtocol) {
        pick(pace.id)
        dismiss()
    }
}

private struct BreatheCautionRow: View {
    let pace: BreathProtocol
    let on: Bool
    let action: () -> Void

    /// The ones the catalog tells some people to avoid altogether stand out more.
    private static let strongest = ["tummo", "bhastrika"]

    var body: some View {
        let strong = pace.mode == .guided || Self.strongest.contains(pace.id)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: MovaMetrics.space2) {
                    Text(pace.shownTitle).font(NeoStyle.rowNumber).foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                    if on { BreatheTick() }
                    Spacer(minLength: MovaMetrics.space2)
                    if pace.mode == .guided {
                        BreatheTag(String(localized: "Timer only"))
                    } else {
                        BreatheBeat(stages: pace.stages).frame(width: 120)
                    }
                }
                Text(pace.shownSubtitle).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                if let caution = pace.shownCaution { BreatheCaution(text: caution).padding(.top, 6) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .neoBlock(strong ? .warm : on ? .rest : .plain, radius: NeoStyle.cardRadius, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// A pace's own warning, word for word.
struct BreatheCaution: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space2) {
            Image(systemName: "exclamationmark").font(.system(size: 11, weight: .black))
                .foregroundStyle(StrandPalette.surfaceRaised)
                .frame(width: 20, height: 20)
                .background(StrandPalette.textPrimary, in: Circle())
                .accessibilityHidden(true)
            Text(text).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - About a pace

/// What a pace is and who should leave it alone. `pace` is nil for the wearer's own locked one.
struct BreatheAbout: View {
    let pace: BreathProtocol?

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Text("About \(pace?.shownTitle ?? String(localized: "Resonance"))")
                .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let pace {
                line(pace.shownSubtitle, NeoStyle.bodyStrong)
                if pace.category == .presence {
                    line(BreathProtocol.shown(BreathProtocolCatalog.presenceIntroTitle), NeoStyle.bodyStrong)
                    line(BreathProtocol.shown(BreathProtocolCatalog.presenceIntroBody), NeoStyle.body)
                }
                line(BreathProtocol.shown(pace.edu), NeoStyle.body)
                if let hint = pace.sessionHint { line(BreathProtocol.shown(hint), NeoStyle.body) }
                if let caution = pace.shownCaution { BreatheCaution(text: caution).padding(.vertical, 2) }
                line(String(localized: "Estimate only — not medical advice. Stop if you feel unwell."), NeoStyle.caption)
            } else {
                line(String(localized: "Your locked resonance pace from the Resonance sweep."), NeoStyle.body)
            }
        }
        .neoBlock()
    }

    private func line(_ text: String, _ font: Font) -> some View {
        Text(text).font(font).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The same words behind the page's info button.
struct BreatheAboutSheet: View {
    let pace: BreathProtocol?

    var body: some View {
        BreathePage(color: nil) {
            BreatheHeader(title: "About this pace", alwaysBack: true)
        } rest: {
            BreatheAbout(pace: pace)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
