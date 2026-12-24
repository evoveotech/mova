import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - The night as hills

/// Turns a night's recorded stages into the runs the hills draw.
enum SleepHillRuns {
    /// A run of one stage, or of nothing recorded when `stage` is nil.
    struct Run: Equatable {
        let stage: SleepStage?
        var seconds: TimeInterval
    }

    /// Neighbours of the same stage become one run and a hole of a minute or more stays a hole.
    ///
    /// A sliver borrows a little width from its longer neighbour so it can still be seen. Only the edge the
    /// two share moves, by less than `sliver`, so every other time on the axis stays where it was.
    static func make(_ segments: [SleepInterval], length: TimeInterval, sliver: Double = 0.008) -> [Run] {
        var runs: [Run] = []
        func add(_ stage: SleepStage?, _ seconds: TimeInterval) {
            guard seconds > 0 else { return }
            if let last = runs.indices.last, runs[last].stage == stage { runs[last].seconds += seconds } else {
                runs.append(Run(stage: stage, seconds: seconds))
            }
        }
        var cursor: TimeInterval = 0
        for segment in segments.sorted(by: { $0.start < $1.start }) where segment.end > cursor {
            var start = max(segment.start, cursor)
            if start - cursor >= 60 { add(nil, start - cursor) } else { start = cursor }
            add(segment.stage, segment.end - start)
            cursor = segment.end
        }
        if length - cursor >= 60 { add(nil, length - cursor) }

        let least = runs.reduce(0) { $0 + $1.seconds } * sliver
        for i in runs.indices where runs[i].seconds < least {
            let beside = [i - 1, i + 1].filter(runs.indices.contains)
            guard let giver = beside.max(by: { runs[$0].seconds < runs[$1].seconds }) else { continue }
            let missing = least - runs[i].seconds
            guard runs[giver].seconds - missing >= least * 2 else { continue }
            runs[giver].seconds -= missing
            runs[i].seconds = least
        }
        return runs
    }
}

private extension SleepStage {
    var hill: NeoHills.Stage {
        switch self {
        case .awake: return .awake
        case .rem:   return .rem
        case .light: return .light
        case .deep:  return .deep
        }
    }
}

extension Night {
    /// How long the drawn night is, from falling asleep to waking.
    var drawnLength: TimeInterval {
        max(TimeInterval(session.endTs - session.effectiveStartTs), realSegments?.map(\.end).max() ?? 0, 60)
    }

    /// The clock at three even points across the night.
    var axisWords: [String] {
        [0, 0.5, 1].map { AppClock.hourMinute(onsetDate.addingTimeInterval(drawnLength * $0)) }
    }
}

/// The stages of one night, with their key, drawn for a dark block.
struct SleepStageChart: View {
    let night: Night
    /// Settings, Appearance, Sleep chart. The hills are the standard one here; the other shapes still apply.
    @AppStorage(SleepChartStyle.storageKey) private var styleRaw = SleepChartStyle.classic.rawValue

    private var style: SleepChartStyle { .resolve(styleRaw) }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            if let real = night.realSegments, real.count >= 2 {
                if style == .classic {
                    hills(SleepHillRuns.make(real, length: night.drawnLength))
                } else {
                    Hypnogram(intervals: real, height: 170, showsStageAxis: false, showsHover: true,
                              nightStart: night.onsetDate, showsTimeAxis: true, filled: style.isFilled,
                              stagePalette: style.stagePalette)
                }
            } else {
                totals
                Text("This night has stage totals only, not when each stage happened.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            NeoKey([SleepStage.deep, .light, .rem, .awake].map {
                .init("\($0.label) \(NeoText.duration(night.stages.minutes($0)))", color($0))
            }, text: NeoStyle.onNight)
        }
        // The block is dark in both themes, so the charts on it always use their dark colours.
        .environment(\.colorScheme, .dark)
    }

    private func color(_ stage: SleepStage) -> Color {
        style == .classic || (night.realSegments?.count ?? 0) < 2
            ? stage.hill.color : StrandPalette.sleepStageColor(stage, palette: style.stagePalette)
    }

    private var spoken: Text {
        let s = night.stages
        func share(_ stage: SleepStage) -> Int { SleepView.stageSharePercent(stage, s) }
        return Text("Sleep stage breakdown: deep \(share(.deep)) percent, light \(share(.light)) percent, REM \(share(.rem)) percent, awake \(share(.awake)) percent")
    }

    /// `NeoHills` cannot leave a hole, so each unbroken stretch is its own drawing, laid side by side.
    private func hills(_ runs: [SleepHillRuns.Run]) -> some View {
        let total = max(1, runs.reduce(0) { $0 + $1.seconds })
        var stretches: [[SleepHillRuns.Run]] = []
        for run in runs {
            if run.stage != nil, let last = stretches.indices.last, stretches[last].last?.stage != nil {
                stretches[last].append(run)
            } else {
                stretches.append([run])
            }
        }
        return VStack(spacing: 0) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(Array(stretches.enumerated()), id: \.offset) { _, stretch in
                        let width = geo.size.width * stretch.reduce(0) { $0 + $1.seconds } / total
                        if stretch.first?.stage == nil {
                            Capsule().fill(NeoStyle.onNightSoft.opacity(0.35)).frame(width: width, height: 2)
                                .frame(height: 146, alignment: .bottom)
                                .frame(height: 170, alignment: .top)
                        } else {
                            NeoHills(stretch.compactMap { run in
                                run.stage.map { .init($0.hill, minutes: run.seconds / 60) }
                            }, axis: [], accessibilityLabel: "")
                            .frame(width: width)
                        }
                    }
                }
            }
            .frame(height: 170)
            HStack {
                ForEach(Array(night.axisWords.enumerated()), id: \.offset) { i, word in
                    if i > 0 { Spacer(minLength: MovaMetrics.space1) }
                    Text(word)
                }
            }
            .font(NeoStyle.label).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(NeoStyle.onNightSoft)
            .padding(.top, -14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var totals: some View {
        let s = night.stages, total = max(1, s.total)
        return GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach([SleepStage.deep, .light, .rem, .awake], id: \.self) { stage in
                    Rectangle().fill(stage.hill.color).frame(width: geo.size.width * s.minutes(stage) / total)
                }
            }
        }
        .frame(height: 44)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

// MARK: - When a night should be read with care

/// Every reason to doubt this night's stages, in the words the app already uses.
struct SleepCaveats: View {
    let night: Night
    let title: Color
    let text: Color
    let fill: Color
    @EnvironmentObject private var repo: Repository

    private var items: [(title: LocalizedStringKey, text: LocalizedStringKey)] {
        var all: [(LocalizedStringKey, LocalizedStringKey)] = []
        if SleepView.stageStagingIsLowConfidence(night, in: repo) {
            all.append(("Low confidence", "This night scored high efficiency but very little deep or REM, more likely a staging estimate miss than a real restorative shortfall. The totals are kept as-is; read the split with care."))
        }
        if SleepView.stageShowsIncompleteNote(night) {
            all.append(("May be incomplete", "Your strap recorded little movement overnight (common on WHOOP 4.0), so this night may be under-detected and the sleep total can read short. Make sure the strap fully synced; the numbers are kept as-is."))
        }
        if let coverage = SleepView.stageCoverage(night), coverage < HypnogramCoverage.minCoverage {
            // Rounded down, so a night just under the limit never prints as the limit.
            let pct = Int((coverage * 100).rounded(.down))
            all.append(("Partly recorded", "Only \(pct)% of this night's window has stage data. The stage totals cover only that part of the night."))
        }
        if repo.activeDeviceIsOura {
            all.append(("Raw on-device stages", "This split is the ring's raw on-device classification read over Bluetooth, not the adjusted stages the Oura app shows. Expect more Awake and less Deep/REM here than in the Oura app for the same night."))
        }
        return all
    }

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            VStack(alignment: .leading, spacing: 2) {
                Label(item.title, systemImage: "exclamationmark.circle").font(NeoStyle.label).foregroundStyle(title)
                Text(item.text).font(NeoStyle.caption).foregroundStyle(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(MovaMetrics.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Through the night

/// What happened between falling asleep and waking: heart rate, each stage against its usual, and movement.
struct SleepThroughNight: View {
    let night: Night

    @EnvironmentObject private var repo: Repository
    @State private var heart: [HRBucket] = []
    /// Picking a stage keeps only that stage's heart rate on the graph.
    @State private var picked: SleepStage?

    private static let slots = 40

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Through the night", note: night.whenLabel)
            heartBlock
            averages
            if (night.realSegments?.count ?? 0) >= 2 { movement }
        }
        .task(id: "\(night.session.startTs)-\(night.session.endTs)") {
            heart = await repo.hrBuckets(from: night.session.startTs, to: night.session.endTs, bucketSeconds: 60)
        }
        .onChange(of: night.session.startTs) { picked = nil }
    }

    // MARK: Heart rate

    private var spans: [NeoCapsules.Span?] {
        let start = night.onsetDate.timeIntervalSince1970, length = night.drawnLength
        let inside = picked.map { stage in (night.realSegments ?? []).filter { $0.stage == stage } }
        var low = [Double?](repeating: nil, count: Self.slots), high = low
        for bucket in heart {
            let at = TimeInterval(bucket.ts) - start
            guard at >= 0, at <= length else { continue }
            if let inside, !inside.contains(where: { at >= $0.start && at <= $0.end }) { continue }
            let i = min(Self.slots - 1, Int(at / length * Double(Self.slots)))
            low[i] = min(low[i] ?? bucket.bpm, bucket.bpm)
            high[i] = max(high[i] ?? bucket.bpm, bucket.bpm)
        }
        return zip(low, high).map { low, high in low.flatMap { l in high.map { .init(l, $0) } } }
    }

    private var heartBlock: some View {
        let spans = spans, known = spans.compactMap { $0 }
        let range = known.isEmpty ? nil
            : "\(Int((known.map(\.low).min() ?? 0).rounded()))–\(Int((known.map(\.high).max() ?? 0).rounded()))"
        return VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Heart rate").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                NeoNumber(range, unit: String(localized: "bpm"), font: NeoStyle.tileNumber)
            }
            .accessibilityElement(children: .combine)
            if known.count >= 2 {
                NeoCapsules(spans, hue: .heart, axis: night.axisWords,
                              accessibilityLabel: String(localized: "Sleeping heart rate through the night")
                                  + (range.map { ", \($0) " + String(localized: "bpm") } ?? ""))
            } else {
                Text("No heart-rate detail for this night")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            if night.stages.total > 0 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: MovaMetrics.space2)],
                          spacing: MovaMetrics.space2) {
                    ForEach([SleepStage.deep, .light, .rem, .awake], id: \.self, content: chip)
                }
                .padding(.top, MovaMetrics.space1)
                insight.font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .neoBlock(.heart)
    }

    private func chip(_ stage: SleepStage) -> some View {
        let percent = SleepView.stageSharePercent(stage, night.stages), on = picked == stage
        return Button { picked = on ? nil : stage } label: {
            VStack(spacing: 0) {
                Text(stage.label).font(NeoStyle.label)
                Text("\(percent)%").font(NeoStyle.rowNumber).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(on ? Color.white : StrandPalette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(on ? NeoHue.heart.solid : NeoStyle.trackOnHue,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(stage.label): \(NeoText.duration(night.stages.minutes(stage))), \(percent) percent of the night")
        .accessibilityHint("Highlights this stage on the sleep chart")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var insight: Text {
        guard let picked else { return Text("Tap a stage to compare with your 30-day typical.") }
        let minutes = night.stages.minutes(picked), now = NeoText.duration(minutes)
        guard let usual = SleepView.stageTypical(picked, days: repo.days) else {
            return Text("\(picked.label): \(now). Not enough history yet for a typical range.")
        }
        let phrase = minutes > usual.hi ? String(localized: "above your usual")
            : minutes < usual.lo ? String(localized: "below your usual") : String(localized: "about your usual")
        return Text(verbatim: picked.label).fontWeight(.bold)
            + Text(" \(now) · typically \(NeoText.duration(usual.lo)) to \(NeoText.duration(usual.hi)), \(phrase).")
    }

    // MARK: Totals against the last 30 days

    @ViewBuilder private var averages: some View {
        if night.stages.asleep > 0 {
            let asleep = SleepView.stageTypical(nil, days: repo.days)?.mean
            let restorative = SleepView.restorativeTypical(days: repo.days)
            LazyVGrid(columns: SleepGrid.two, spacing: SleepGrid.gap) {
                NeoReadingTile("Time asleep", value: NeoText.duration(night.stages.asleep),
                                 note: typically(asleep), hue: .rest)
                NeoReadingTile("Restorative sleep", value: NeoText.duration(night.stages.deep + night.stages.rem),
                                 note: typically(restorative), hue: .rest)
            }
        }
    }

    private func typically(_ minutes: Double?) -> String {
        minutes.map { String(localized: "typically \(NeoText.duration($0))") }
            ?? String(localized: "Still learning your usual")
    }

    // MARK: Movement

    private var movement: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Movement").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text("Move, relative to tonight").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            if night.motionEpochs.count >= 2 {
                let parts = NeoGraph.thin(night.motionEpochs.map { Optional($0) }, to: Self.slots)
                NeoCapsules(parts.map { $0.map { .init(0, $0) } }, hue: .rest, axis: night.axisWords, height: 96,
                              accessibilityLabel: movementSpoken(parts))
            } else {
                Text("No movement detail for this night")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityLabel("No movement detail recorded for this night")
            }
        }
        .neoBlock()
    }

    private func movementSpoken(_ parts: [Double?]) -> String {
        guard let most = parts.indices.max(by: { (parts[$0] ?? 0) < (parts[$1] ?? 0) }), (parts[most] ?? 0) > 0 else {
            return String(localized: "Movement during sleep")
        }
        let at = (Double(most) + 0.5) / Double(parts.count) * night.drawnLength
        let clock = AppClock.hourMinute(night.onsetDate.addingTimeInterval(at))
        return String(localized: "Movement during sleep, most around \(clock)")
    }
}
