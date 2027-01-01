import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Stress
//
// `StressView` loads and scores everything and hands the figures over; this file only lays them out.

struct StressPage: View {
    let model: StressModel
    /// nil while the day's heart rate is still being read.
    let daytime: DaytimeStress.Result?
    let usesPersonalBaseline: Bool
    let stressIndex: StressIndex.Components?
    let freqHRV: HRVFreqDomain.Bands?
    @Binding var range: ExploreRange
    @Binding var showBreathe: Bool

    @Environment(\.stressNudgeCenter) private var nudgeCenter

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            StressHero(model: model, daytime: daytime, usesPersonalBaseline: usesPersonalBaseline)
            if let nudgeCenter {
                StressCheckInCard(center: nudgeCenter) { showBreathe = true }
            }
            StressBreatheCard(sustainedRun: daytime?.sustainedHigh == true ? daytime?.sustainedRun : nil) {
                showBreathe = true
            }
            StressTrend(points: model.fullTrend, range: $range)
            NeoSectionTitle("Behind it", note: String(localized: "vs 30-day baseline"))
            StressMarkers(model: model, stressIndex: stressIndex, freqHRV: freqHRV)
            NeoSectionTitle("How this is computed")
            StressMethod(usingStored: model.usingStored, stressIndex: stressIndex, freqHRV: freqHRV)
        }
        .sheet(isPresented: $showBreathe) {
            NavigationStack {
                BreathingView().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showBreathe = false } }
                }
            }
        }
    }
}

// MARK: - Colours and words

private extension StressBand {
    var fill: Color {
        switch self {
        case .low:    return NeoHue.charge.mid
        case .medium: return NeoHue.warm.mid
        case .high:   return NeoHue.effort.strong
        }
    }

    var word: String {
        switch self {
        case .low:    return String(localized: "Calm")
        case .medium: return String(localized: "Medium")
        case .high:   return String(localized: "High")
        }
    }
}

// MARK: - Hero

private struct StressHero: View {
    let model: StressModel
    let daytime: DaytimeStress.Result?
    let usesPersonalBaseline: Bool

    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        let mood: CharacterMood = model.band == .high ? .low : .steady
        VStack(alignment: .leading, spacing: 0) {
            CharacterScene(character: character, pose: .named(mood, for: character), mood: mood,
                           height: 196, characterWidth: 212)
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                VStack(alignment: .leading, spacing: 4) {
                    score
                    Text(model.explanation).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                day
            }
            .padding(.horizontal, NeoStyle.blockPadding)
            .padding(.top, 14)
            .padding(.bottom, NeoStyle.blockPadding)
        }
        .background(StrandPalette.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }

    private var score: some View {
        // The score belongs to the day, not to this minute, so it is not labelled "right now".
        VStack(alignment: .leading, spacing: 0) {
            Text("Today").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            let layout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: MovaMetrics.space3))
            layout {
                Text(model.band.word).font(NeoStyle.heroNumber).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                NeoNumber(StressTrace.formatLevel(model.score), unit: String(localized: "of 3"),
                            font: NeoStyle.tileNumber)
                    .layoutPriority(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Stress \(StressTrace.formatLevel(model.score)) of 3, \(model.band.word)"))
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var day: some View {
        if let daytime {
            if daytime.scored.isEmpty {
                note(Text("No intraday stress data yet today."))
                masked(daytime)
            } else {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    summary(daytime)
                    StressHourBars(hours: daytime.hours, height: 104, readable: true)
                    StressKey(totals: StressTotals(hours: daytime.hours))
                    note(Text(caption))
                    masked(daytime)
                }
            }
        } else {
            Text("Reading today's heart rate…").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 150)
        }
    }

    private func summary(_ day: DaytimeStress.Result) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { average(day); Spacer(minLength: MovaMetrics.space2); peak(day) }
            VStack(alignment: .leading, spacing: 2) { average(day); peak(day) }
        }
        .font(NeoStyle.label)
        .foregroundStyle(StrandPalette.textSecondary)
    }

    @ViewBuilder private func average(_ day: DaytimeStress.Result) -> some View {
        if let mean = day.dayMean {
            Text("avg \(StressTrace.formatLevel(mean)) · \(day.scored.count)h")
        }
    }

    /// The tallest bar drawn below, so the words and the picture agree.
    @ViewBuilder private func peak(_ day: DaytimeStress.Result) -> some View {
        if let top = day.peak, let level = top.level {
            Text("peak \(StressTrace.formatLevel(level)) · \(StressHourBars.hourWord(top.startTs))")
        }
    }

    private var caption: LocalizedStringKey {
        usesPersonalBaseline
            ? "Each bar is one waking hour on the 0 to 3 scale, scored against your personal daytime baseline (how your own days usually run)."
            : "Each bar is one waking hour on the 0 to 3 scale, scored against your own calm hours today."
    }

    @ViewBuilder private func masked(_ day: DaytimeStress.Result) -> some View {
        if let words = stressActivityMaskedHoursCaption(day.activityMaskedHours) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(StressHourBars.maskedColor).frame(width: 7, height: 7).accessibilityHidden(true)
                note(Text(words))
            }
        }
    }

    private func note(_ text: Text) -> some View {
        text.font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The three bands and how many scored hours sat in each.
private struct StressKey: View {
    let totals: StressTotals

    var body: some View {
        let bands: [StressBand] = [.low, .medium, .high]
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { ForEach(bands, id: \.self) { item($0) } }
            VStack(alignment: .leading, spacing: 6) { ForEach(bands, id: \.self) { item($0) } }
        }
    }

    private func item(_ band: StressBand) -> some View {
        let hours = totals.hours(band)
        return HStack(spacing: 6) {
            Circle().fill(band.fill).frame(width: 11, height: 11)
            Text(verbatim: "\(band.word) \(hours > 0 ? String(localized: "\(hours)h") : "–")")
                .font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The day as bars

/// The day's stress as thick bars, coloured by band. Bars sit where their hour falls, so an hour without a
/// score stays a gap; an hour left out because the wearer was moving gets a dot. Also draws the hosted
/// Today card, through `DaytimeLoadLine`.
struct StressHourBars: View {
    let hours: [DaytimeStress.HourPoint]
    var height: CGFloat = 96
    /// Tap or slide to read one bar. Off on Today, where a sideways slide changes the day.
    var readable = false
    @State private var picked: Int?

    static let maskedColor = NeoHue.plain.mid

    private struct Slots {
        let start: Int, step: Int, count: Int
        func index(_ ts: Int) -> Int { (ts - start) / step }
    }

    private var slots: Slots? {
        guard let first = hours.first?.startTs, let last = hours.last?.startTs else { return nil }
        let step = zip(hours.dropFirst(), hours).map { $0.startTs - $1.startTs }.filter { $0 > 0 }.min()
            ?? DaytimeStress.bucketSeconds
        return Slots(start: first, step: step, count: (last - first) / step + 1)
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                Canvas { ctx, size in draw(&ctx, size) }
                    .contentShape(Rectangle())
                    .onTapGesture { pick($0.x, geo.size.width, toggles: true) }
                    .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { d in
                        if abs(d.translation.width) > abs(d.translation.height) {
                            pick(d.location.x, geo.size.width, toggles: false)
                        }
                    }.onEnded { _ in picked = nil })
                    .allowsHitTesting(readable)
            }
            .frame(height: height)
            axis
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .onChange(of: hours) { _, _ in picked = nil }
    }

    @ViewBuilder private var axis: some View {
        if let first = hours.first?.startTs, let last = hours.last?.startTs {
            HStack {
                Text(Self.hourWord(first))
                if last - first >= 4 * 3600 {
                    Spacer()
                    Text(Self.hourWord((first + last) / 2))
                }
                if last > first {
                    Spacer()
                    Text(Self.hourWord(last))
                }
            }
            .font(NeoStyle.noteStrong)
            .foregroundStyle(StrandPalette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
    }

    /// "2 PM" or "14", as the device writes hours.
    static func hourWord(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour())
    }

    private static func timeWord(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .omitted, time: .shortened)
    }

    private var spoken: String {
        let scored = hours.compactMap { p in p.level.map { "\(Self.timeWord(p.startTs)) \(StressTrace.formatLevel($0))" } }
        guard !scored.isEmpty else { return String(localized: "No intraday stress data yet today.") }
        return String(localized: "Autonomic load today: \(scored.joined(separator: ", "))")
    }

    private func geometry(_ width: CGFloat, _ count: Int) -> (step: CGFloat, bar: CGFloat) {
        let n = CGFloat(max(1, count))
        let bar = min(18, max(3, width / n * 0.73))
        return (count > 1 ? (width - bar) / (n - 1) : 0, bar)
    }

    private func pick(_ x: CGFloat, _ width: CGFloat, toggles: Bool) {
        guard let slots else { return }
        let g = geometry(width, slots.count)
        let slot = g.step > 0 ? Int(((x - g.bar / 2) / g.step).rounded()) : 0
        guard let hit = hours.firstIndex(where: { slots.index($0.startTs) == slot && $0.level != nil }) else { return }
        picked = toggles && picked == hit ? nil : hit
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        guard let slots else { return }
        let g = geometry(size.width, slots.count)
        let shown = picked.flatMap { hours.indices.contains($0) ? $0 : nil }
        let room = size.height - (shown == nil ? 0 : 28)
        for (i, hour) in hours.enumerated() {
            let x = CGFloat(slots.index(hour.startTs)) * g.step
            if let level = hour.level {
                let tall = max(g.bar, room * NeoGraph.fraction(level, in: 0...StressTrace.domainMax))
                let color = StressBand(score: level).fill
                ctx.fill(Path(roundedRect: CGRect(x: x, y: size.height - tall, width: g.bar, height: tall),
                              cornerRadius: g.bar / 2),
                         with: .color(shown == nil || shown == i ? color : color.opacity(0.45)))
            } else if hour.maskedForActivity {
                let dot = min(7, g.bar)
                ctx.fill(Path(ellipseIn: CGRect(x: x + (g.bar - dot) / 2, y: size.height - dot, width: dot, height: dot)),
                         with: .color(Self.maskedColor))
            }
        }
        if let shown, let level = hours[shown].level {
            let words = ctx.resolve(Text(verbatim: "\(Self.timeWord(hours[shown].startTs))  \(StressTrace.formatLevel(level))")
                .font(StrandFont.style(.footnote, weight: .bold)).foregroundColor(StrandPalette.surfaceRaised))
            let w = words.measure(in: size).width + 20
            let middle = CGFloat(slots.index(hours[shown].startTs)) * g.step + g.bar / 2
            let left = min(size.width - w, max(0, middle - w / 2))
            ctx.fill(Path(roundedRect: CGRect(x: left, y: 0, width: w, height: 24), cornerRadius: 12),
                     with: .color(StrandPalette.textPrimary))
            ctx.draw(words, at: CGPoint(x: left + w / 2, y: 12))
        }
    }
}

// MARK: - Breathe

private struct StressBreatheCard: View {
    /// Hours in a row in the high band, once the engine calls the run sustained.
    let sustainedRun: Int?
    let breathe: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space3))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space3))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                if let sustainedRun {
                    Text("Sustained high stress").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Text("\(sustainedRun)h elevated").font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                    Text("Your last \(sustainedRun) hours have stayed in the high band. A few minutes of paced breathing can help downshift your nervous system.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Text("Take a minute").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Text("A few minutes of slow breathing.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Breathe", action: breathe).buttonStyle(NeoButtonStyle()).fixedSize()
                .accessibilityHint(Text("Start a Breathe session"))
        }
        .neoBlock(.rest)
    }
}

// MARK: - Trend

private struct StressTrend: View {
    let points: [TrendPoint]
    @Binding var range: ExploreRange

    var body: some View {
        if points.count >= 2 {
            let window = StressTrendWindow(points: points, range: range)
            NeoSectionTitle(window.isThisWeek ? "This week" : "Stress trend",
                              note: window.isThisWeek ? "" : window.shown.name)
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                NeoPillars(window.bars, hue: .warm, height: 150, range: 0...max(1, window.peak),
                             format: { StressTrace.formatLevel($0) })
                Text("Average \(StressTrace.formatLevel(window.average)) over \(window.days) days")
                    .font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                if window.daysPerBar > 1 {
                    Text("Each bar averages \(window.daysPerBar) days.")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .neoBlock(.warm)
            SegmentedPillControl(ExploreRange.allCases, selection: $range, adaptsToAvailableWidth: true) { $0.label }
                .frame(maxWidth: .infinity)
        } else {
            NeoSectionTitle("Stress trend")
            Text("Not enough recent days to chart a trend yet. Import a history or keep wearing your strap.")
                .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 100)
                .neoBlock(.warm)
        }
    }
}

/// The chosen stretch of history as at most 31 bars. A day without a score keeps its place.
struct StressTrendWindow {
    /// The range actually drawn: everything, when the chosen one holds fewer than two scored days.
    let shown: ExploreRange
    let bars: [NeoBar]
    let average: Double
    let peak: Double
    let days: Int
    let daysPerBar: Int
    /// False for an old import, whose newest seven days are not this week's.
    let isThisWeek: Bool

    init(points all: [TrendPoint], range: ExploreRange) {
        var calendar = Calendar(identifier: .gregorian)
        // Trend dates are day keys read as UTC midnights.
        calendar.timeZone = .gmt
        let last = all.last?.date ?? Date()
        var points = all, shown = ExploreRange.all, start = all.first?.date ?? last
        if let span = range.days {
            let from = last.addingTimeInterval(-Double(span - 1) * 86_400)
            let slice = all.filter { $0.date >= from }
            if slice.count >= 2 { points = slice; shown = range; start = from }
        }
        let count = max(1, Int((last.timeIntervalSince(start) / 86_400).rounded()) + 1)
        let perBar = count <= 31 ? 1 : count <= 190 ? 7 : max(30, Int((Double(count) / 24).rounded(.up)))
        // Counted back from the newest day, so the last bar is always a full one.
        let slots = (count + perBar - 1) / perBar
        var grouped = [[Double]](repeating: [], count: slots)
        for p in points {
            let ago = Int((last.timeIntervalSince(p.date) / 86_400).rounded())
            let slot = slots - 1 - ago / perBar
            if grouped.indices.contains(slot) { grouped[slot].append(p.value) }
        }

        let day = Date.FormatStyle(timeZone: .gmt).day().month(.abbreviated)
        let dated = Date.FormatStyle(timeZone: .gmt).weekday(.abbreviated).day().month(.abbreviated)
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        self.bars = grouped.enumerated().map { i, values in
            let end = last.addingTimeInterval(-Double((slots - 1 - i) * perBar) * 86_400)
            let begin = max(start, end.addingTimeInterval(-Double(perBar - 1) * 86_400))
            let label = slots <= 7 ? letters[calendar.component(.weekday, from: end) - 1]
                : i == 0 || i == slots / 2 || i == slots - 1 ? end.formatted(day) : ""
            return NeoBar(label, values.isEmpty ? nil : values.reduce(0, +) / Double(values.count),
                            detail: perBar == 1 ? end.formatted(dated) : "\(begin.formatted(day)) – \(end.formatted(day))")
        }
        self.shown = shown
        self.isThisWeek = shown == .week && Date().timeIntervalSince(last) < 7 * 86_400
        self.average = points.map(\.value).reduce(0, +) / Double(max(1, points.count))
        self.peak = self.bars.compactMap(\.value).max() ?? 0
        self.days = points.count
        self.daysPerBar = perBar
    }
}

// MARK: - Markers

private struct StressMarkers: View {
    let model: StressModel
    let stressIndex: StressIndex.Components?
    let freqHRV: HRVFreqDomain.Bands?
    @Environment(\.dynamicTypeSize) private var textSize

    private struct Marker: Identifiable {
        let id: Int
        let title: LocalizedStringKey
        let value: String?
        var unit: String?
        var note: String?
        /// True toward stress, false toward recovery, nil when the note is not a change.
        var stressful: Bool?
        var up = false
    }

    private var markers: [Marker] {
        let hrv = change(model.hrvDelta, higherIsStress: false)
        let rhr = change(model.rhrDelta, higherIsStress: true)
        var out = [
            Marker(id: 0, title: "HRV", value: model.hrvToday.map { "\(Int($0.rounded()))" }, unit: "ms",
                   note: hrv.note, stressful: hrv.stressful, up: hrv.up),
            Marker(id: 1, title: "Resting HR", value: model.rhrToday.map { "\($0)" }, unit: String(localized: "bpm"),
                   note: rhr.note, stressful: rhr.stressful, up: rhr.up),
            Marker(id: 2, title: "Calm time", value: model.fullTrend.isEmpty ? nil : model.calmTimeValue,
                   note: model.calmTimeCaption),
        ]
        // Each is there only when its engine had enough clean beats to answer.
        if let stressIndex {
            out.append(Marker(id: 3, title: "Stress index", value: "\(Int(stressIndex.si.rounded()))",
                              note: String(localized: "Higher is more rigid")))
        }
        if let ratio = freqHRV?.lfhf {
            out.append(Marker(id: 4, title: "Autonomic balance", value: StressTrace.formatRatio(ratio), unit: "LF/HF",
                              note: String(localized: "Higher leans to stress")))
        }
        if let hf = freqHRV?.hf, hf > 0 {
            out.append(Marker(id: 5, title: "HF power", value: "\(Int(hf.rounded()))",
                              note: String(localized: "The resting part of HRV")))
        }
        return out
    }

    /// Nothing at all when today or the baseline is missing: a first week has no baseline to sit on.
    private func change(_ delta: Double?, higherIsStress: Bool) -> (note: String?, stressful: Bool?, up: Bool) {
        guard let delta else { return (nil, nil, false) }
        guard abs(delta) >= 0.5 else { return (String(localized: "at baseline"), nil, false) }
        let up = delta > 0
        return (String(localized: "\(up ? "+" : "−")\(Int(abs(delta).rounded())) vs base"), up == higherIsStress, up)
    }

    var body: some View {
        let all = markers, across = textSize.isAccessibilitySize ? 1 : 2
        VStack(spacing: MovaMetrics.rowSpacing) {
            ForEach(Array(stride(from: 0, to: all.count, by: across)), id: \.self) { start in
                HStack(spacing: MovaMetrics.rowSpacing) {
                    ForEach(all[start..<min(all.count, start + across)]) { tile($0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tile(_ m: Marker) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(m.title).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            NeoNumber(m.value, unit: m.unit, font: NeoStyle.factNumber)
            if let note = m.note {
                HStack(spacing: 4) {
                    if let stressful = m.stressful {
                        Image(systemName: m.up ? "arrow.up" : "arrow.down").font(NeoStyle.noteStrong)
                            .foregroundStyle(stressful ? NeoHue.effort.strong : NeoHue.charge.strong)
                            .accessibilityHidden(true)
                    }
                    Text(note).font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .neoBlock(radius: NeoStyle.factRadius, padding: 14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - How it is worked out

private struct StressMethod: View {
    let usingStored: Bool
    let stressIndex: StressIndex.Components?
    let freqHRV: HRVFreqDomain.Bands?

    private var source: LocalizedStringKey {
        usingStored ? "Today's value is your recorded daily stress score (0-3)."
            : "Stress is derived from two autonomic signals."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Text(source).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
            detail("We compare today's resting heart rate and HRV to your own 30-day baseline. A higher-than-usual resting HR and a lower-than-usual HRV both push the score up, classic signs the body is activated. The combined shift is mapped onto a 0-3 scale: 0 is calm, 1.5 sits at your baseline, 3 is highly activated.")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { bands }
                VStack(alignment: .leading, spacing: 6) { bands }
            }
            if stressIndex != nil || freqHRV?.lfhf != nil || (freqHRV?.hf ?? 0) > 0 {
                Rectangle().fill(NeoStyle.track).frame(height: 1)
                if stressIndex != nil {
                    lens("Baevsky Stress Index", "Autonomic rigidity from your heart-rate rhythm. Higher means a more rigid, stressed rhythm.")
                }
                if freqHRV?.lfhf != nil {
                    lens("Autonomic balance (LF/HF)", "Sympathetic vs parasympathetic tone from frequency-domain HRV. Higher leans sympathetic (stress-ward).")
                }
                if (freqHRV?.hf ?? 0) > 0 {
                    lens("HF power", "Parasympathetic (rest) band of your HRV.")
                }
                detail("These are extra, on-demand HRV lenses computed from today's R-R intervals. They are informational and do not change the stress score above.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .neoBlock()
    }

    @ViewBuilder private var bands: some View {
        band(.low, "0-1")
        band(.medium, "1-2")
        band(.high, "2-3")
    }

    private func band(_ band: StressBand, _ span: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(band.fill).frame(width: 11, height: 11)
            Text(verbatim: "\(band.word) \(span)").font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ words: LocalizedStringKey) -> some View {
        Text(words).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
    }

    private func lens(_ title: LocalizedStringKey, _ words: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
            detail(words)
        }
        .accessibilityElement(children: .combine)
    }
}
