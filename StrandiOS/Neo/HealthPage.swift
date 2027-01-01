import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - MOVA Health

/// The page draws its own scroll view because its red header runs edge to edge, up behind the status bar.
struct HealthPage: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    HeartRateSection().id("health.top")
                    Group {
                        // No history yet depends on the live reading, so that choice sits in its own leaf.
                        if repo.days.isEmpty { HealthFirstRun() } else { HealthStack() }
                    }
                    .padding(.horizontal, MovaMetrics.screenHPadding)
                    .padding(.top, MovaMetrics.space3)
                    .padding(.bottom, MovaMetrics.tabBarClearance)
                    .frame(maxWidth: 700, alignment: .leading)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .refreshable { await repo.refresh() }
            .onChange(of: scrollToTopSignal) { _, _ in
                withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo("health.top", anchor: .top) }
            }
        }
        .neoPage()
    }
}

private struct HealthFirstRun: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if HealthHeart.shown(median: model.bpm, reported: live.heartRate, rr: live.rr) != nil {
            HealthStack()
        } else {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                ComingSoon(what: "No biometrics yet. Import your WHOOP export (and Apple Health if you have it) in Data Sources to fill this in.")
                HealthRecords()
            }
        }
    }
}

private struct HealthStack: View {
    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            VitalsSection()
            HealthAges()
            HealthBehindCharge()
            SkinTempSection()
            HealthRecords()
        }
    }
}

// MARK: - Heart rate

/// The live heart rate. It is redrawn every second, so nothing else may live in here.
struct HealthHeartHeader: View {
    let bpm: Int?
    let derived: Bool
    let fraction: Double
    let zone: Int
    let hrMax: Int
    let samples: [LiveHRSample]
    @Environment(\.neoShowsBack) private var showsBack
    @Environment(\.dismiss) private var dismiss

    private var state: String {
        derived ? String(localized: "Estimated from R-R interval")
            : bpm != nil ? String(localized: "Streaming live") : String(localized: "Awaiting strap")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space3) {
                if showsBack { NeoIconButton(symbol: "chevron.left", label: "Back") { dismiss() } }
                Text("Health").font(showsBack ? NeoStyle.headline : NeoStyle.screenTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .frame(minHeight: NeoStyle.minHitTarget)
            VStack(alignment: .leading, spacing: 0) {
                HealthEnds(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Heart rate").font(NeoStyle.name)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(bpm.map(String.init) ?? "–").font(.system(size: 84, weight: .semibold)).monospacedDigit()
                            Text("bpm").font(NeoStyle.blockNumber)
                        }
                        .lineLimit(1).minimumScaleFactor(0.5)
                    }
                } trailing: {
                    HealthTag(state, fill: .white, ink: NeoStyle.onScene)
                        .padding(.bottom, 14)
                }
                .accessibilityElement(children: .combine)
                HealthHeartStrip(samples: samples)
                HStack {
                    Text("3 min ago")
                    Spacer()
                    Text("Now")
                }
                .font(NeoStyle.label)
                .padding(.top, MovaMetrics.space1)
                .accessibilityHidden(true)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(1...5, id: \.self) { step in
                        Text("\(step)").font(NeoStyle.name).foregroundStyle(NeoStyle.onScene)
                            .frame(maxWidth: .infinity)
                            .frame(height: CGFloat(22 + step * 6))
                            .background(Color.white.opacity(bpm != nil && step == zone ? 1 : 0.55),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.top, MovaMetrics.space3)
                .accessibilityHidden(true)
                HStack {
                    Text(bpm == nil ? String(localized: "No zone yet") : String(localized: "Zone \(zone)"))
                    Spacer()
                    if bpm != nil { Text("\(Int((fraction * 100).rounded()))% of max") }
                    Spacer()
                    Text("Max HR \(hrMax)")
                }
                .font(NeoStyle.name)
                .padding(.top, 10)
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, MovaMetrics.space1)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, MovaMetrics.screenHPadding)
        .padding(.top, showsBack ? MovaMetrics.space3 : MovaMetrics.space6)
        .padding(.bottom, 22)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(bottomLeadingRadius: 36, bottomTrailingRadius: 36, style: .continuous)
                .fill(NeoHue.heart.solid)
                // Reaches behind the status bar and stays red when the page is pulled down.
                .padding(.top, -900)
        }
    }
}

/// The last three minutes as 36 five-second bars. A gap stays a dot.
private struct HealthHeartStrip: View {
    let samples: [LiveHRSample]

    private var bars: [Double?] {
        guard let end = samples.last?.date else { return Array(repeating: nil, count: 36) }
        var sums = [Double](repeating: 0, count: 36), counts = [Int](repeating: 0, count: 36)
        for sample in samples {
            let slot = 35 - Int(end.timeIntervalSince(sample.date) / 5)
            guard (0..<36).contains(slot) else { continue }
            sums[slot] += sample.bpm
            counts[slot] += 1
        }
        return (0..<36).map { counts[$0] > 0 ? sums[$0] / Double(counts[$0]) : nil }
    }

    var body: some View {
        let bars = bars, known = bars.compactMap { $0 }
        Canvas { ctx, size in
            let range = NeoGraph.scale(known), step = size.width / 36
            for (i, value) in bars.enumerated() {
                let h = value.map { max(8, size.height * NeoGraph.fraction($0, in: range)) } ?? 5
                let rect = CGRect(x: CGFloat(i) * step + (step - 6) / 2, y: size.height - h, width: 6, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 3),
                         with: .color(.white.opacity(value == nil ? 0.35 : i == 35 ? 1 : 0.55)))
            }
        }
        .frame(height: 48)
        .accessibilityElement()
        .accessibilityLabel("Live heart rate over time")
        .accessibilityValue(known.isEmpty ? String(localized: "No data")
            : "\(Int((known.min() ?? 0).rounded())) – \(Int((known.max() ?? 0).rounded())) bpm")
    }
}

// MARK: - Vital signs

struct HealthVitals: View {
    let readings: [BodyVitalReading]
    private static let order = ["hrv", "rhr", "spo2", "resp", "skin", "spo2raw"]

    var body: some View {
        let sorted = Self.order.compactMap { key in readings.first { $0.key == key } }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Vital signs") {
                if let day = BodyVitalSigns.latestDayLabel(readings) { Text("Latest, \(day)") }
            }
            VStack(spacing: 4) { ForEach(sorted) { HealthVitalRow(reading: $0) } }
                .clipShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
            SettingsNote(settingsText("Once MOVA has 14 nights of history, in-range compares each vital to your own baseline (approximate, not medical advice); until then, typical adult ranges apply."))
        }
    }
}

private struct HealthVitalRow: View {
    let reading: BodyVitalReading
    @Environment(\.dynamicTypeSize) private var textSize

    private var hue: NeoHue {
        switch reading.key {
        case "hrv":  return .charge
        case "rhr":  return .heart
        case "spo2": return .oxygen
        case "resp": return .breath
        case "skin": return .warm
        default:     return .plain
        }
    }

    private var name: String {
        switch reading.key {
        case "spo2":    return String(localized: "Blood oxygen")
        case "resp":    return String(localized: "Breathing")
        case "spo2raw": return String(localized: "Raw oxygen")
        default:        return reading.label
        }
    }

    private var unit: String {
        switch reading.key {
        case "resp":    return String(localized: "a minute")
        case "spo2raw": return String(localized: "counts")
        default:        return reading.unit
        }
    }

    /// The verdict first, then the night it came from and who measured it.
    private var notes: [String] {
        guard let day = reading.day else { return [healthText(reading.missingCaption)] }
        let verdict = [reading.secondary, reading.stateText, reading.caveat].compactMap { $0 }.joined(separator: ", ")
        let from = [BodyVitalReading.dayLabel(day), BodyVitalReading.sourceLabel(reading.source, key: reading.key)]
            .compactMap { $0 }.joined(separator: ", ")
        return [healthText(verdict), healthText(from)]
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    ForEach(notes, id: \.self) { Text($0).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let trail = reading.sparkline, trail.count > 1, reading.value != nil, !textSize.isAccessibilitySize {
                    NeoMiniBars(trail.suffix(7).map { Optional($0) }, hue: hue).frame(width: 80)
                }
                VStack(alignment: .trailing, spacing: 0) {
                    NeoNumber(reading.value.map(reading.format), font: NeoStyle.tileNumber)
                    if reading.value != nil {
                        Text(unit).font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                .frame(minWidth: 72, alignment: .trailing)
            }
            // The row content stays one flattened element; the ⓘ sits beside it so it remains a
            // distinct, reachable control (a button inside `.ignore`d children is inaccessible).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(healthText(reading.accessibilityText))
            // FR-003 twin of the Android vital-detail header ⓘ (HealthScreen.kt).
            if let ex = reading.explanation {
                MetricExplanationAction(metric: ex.metric, context: ex.context)
            }
        }
        .padding(.horizontal, NeoStyle.blockPadding)
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .background(hue.pale)
    }
}

// MARK: - Behind your Charge

private struct HealthBehindCharge: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let found = ChargeContributors(days: repo.days)
        let need = Baselines.minNightsSeed
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Behind your Charge",
                              note: found.ready ? String(localized: "Solid")
                                  : String(localized: "Calibrating (\(found.priorCount) of \(need))"))
            if !found.ready {
                VStack(alignment: .leading, spacing: 10) {
                    HealthSegments(fraction: Double(found.priorCount) / Double(max(1, need)),
                                   color: NeoHue.charge.strong, count: need)
                    HealthWords(String(localized: "Typical ranges apply until your baselines are learned."))
                }
                .neoBlock(.charge)
            }
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
                                         count: textSize.isAccessibilitySize ? 2 : 4), spacing: MovaMetrics.space3) {
                    ForEach(found.items, id: \.key) { HealthTube(item: $0, ready: found.ready) }
                }
                HealthWords(String(localized: "Baselines are learned on-device over your first 14 days. Until then, typical ranges apply."))
            }
            .neoBlock()
        }
    }
}

private struct HealthTube: View {
    let item: ChargeContributors.Item
    let ready: Bool
    private static let tall: CGFloat = 112

    private var hue: NeoHue {
        switch item.key {
        case "hrv":   return .charge
        case "rhr":   return .heart
        case "sleep": return .rest
        default:      return .oxygen
        }
    }

    private var name: LocalizedStringKey {
        switch item.key {
        case "rhr":  return "Resting"
        case "resp": return "Breathing"
        default:     return item.label
        }
    }

    var body: some View {
        let strength = ready ? item.strength : nil
        let fill = Self.tall * (strength ?? 0) / 100
        // White words need colour behind them; on a low fill they stand above it instead.
        let inside = fill >= 38
        let word = ready ? (item.word == "—" ? "–" : item.word) : String(localized: "Calibrating")
        let detail = item.detail == "—" ? "–" : item.detail
        VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                hue.pale
                UnevenRoundedRectangle(topLeadingRadius: min(NeoStyle.factRadius, fill / 2),
                                       topTrailingRadius: min(NeoStyle.factRadius, fill / 2), style: .continuous)
                    .fill(hue.solid).frame(height: fill)
                Text(detail).font(NeoStyle.name).monospacedDigit()
                    .foregroundStyle(inside ? Color.white : StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 6)
                    .padding(.bottom, inside ? MovaMetrics.space3 : fill + 8)
            }
            .frame(height: Self.tall)
            .clipShape(RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
            Text(name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary).padding(.top, 6)
            Text(word).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.label))
        .accessibilityValue("\(detail), \(word)")
    }
}

// MARK: - Strap and records

private struct HealthRecords: View {
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Strap and records")
            SyncStatusSection()
            HealthPair {
                tile("Lab Book", String(localized: "Keep your bloods, BP and body numbers private, on \(Platform.deviceNounPhrase)."),
                     symbol: "books.vertical.fill", hue: .oxygen) { router.openLabBook() }
                tile("Your Data, Fused", String(localized: "The best-sourced number per metric across every band you use."),
                     symbol: "square.stack.3d.up.fill", hue: .warm) { router.openFusedRecord() }
            }
            // Spec 034 — the muscle map pushes INSIDE the Health stack (a value route so a
            // tab re-tap can pop it), not through the router's pillar sheet.
            NavigationLink(value: TabRoute.muscles) {
                tileFace("Muscles", String(localized: "Balance, weekly sets and best lifts, on a body map."),
                         symbol: "figure.strengthtraining.traditional", hue: .heart)
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityElement(children: .combine)
        }
    }

    private func tile(_ title: LocalizedStringKey, _ words: String, symbol: String, hue: NeoHue,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            tileFace(title, words, symbol: symbol, hue: hue)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
    }

    private func tileFace(_ title: LocalizedStringKey, _ words: String, symbol: String,
                          hue: NeoHue) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol).font(NeoStyle.factNumber).foregroundStyle(StrandPalette.textPrimary)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            HealthWords(words).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
        .neoBlock(hue, radius: NeoStyle.readingRadius, padding: MovaMetrics.space4)
    }
}

/// The strap's stored history: where it stands, and the button that fetches it now.
struct HealthSyncBlock: View {
    @ObservedObject var live: LiveState
    let helper: String
    let canSync: Bool
    let hint: LocalizedStringKey
    let sync: () -> Void

    private var title: String {
        if live.backfilling { return String(localized: "Syncing strap history…") }
        if !live.connected { return String(localized: "No strap connected") }
        if live.lastSyncedAt != nil { return String(localized: "History synced") }
        return live.historyReady ? String(localized: "Ready to sync") : String(localized: "Pairing…")
    }

    private var note: String {
        let link = !live.connected ? String(localized: "Offline")
            : live.bonded ? String(localized: "Connected") : String(localized: "Pairing…")
        if live.backfilling, live.syncChunksThisSession > 0 {
            return String(localized: "\(live.syncChunksThisSession) chunks pulled")
        }
        if live.connected, !live.backfilling, let last = live.lastSyncedAt { return "\(relativeAgo(last)), \(link)" }
        return link
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HealthEnds(alignment: .center) {
                HStack(spacing: MovaMetrics.space3) {
                    NeoSpot("sensor.tag.radiowaves.forward.fill", hue: live.connected ? .charge : .plain, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            } trailing: {
                Button(live.backfilling ? "Syncing…" : "Sync now", action: sync)
                    .buttonStyle(SettingsButtonStyle(wide: false))
                    .disabled(!canSync)
                    .accessibilityHint(hint)
            }
            HealthWords(helper)
        }
        .neoBlock()
    }
}
