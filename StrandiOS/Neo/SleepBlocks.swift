import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Shared layout and words

enum SleepGrid {
    static let gap: CGFloat = 10
    static let two = [GridItem(.flexible(), spacing: gap), GridItem(.flexible(), spacing: gap)]
}

extension Stages {
    func minutes(_ stage: SleepStage) -> Double {
        switch stage {
        case .awake: return awake
        case .light: return light
        case .deep:  return deep
        case .rem:   return rem
        }
    }
}

extension Night {
    /// "Last night" only when it was; any other night says its date.
    var whenLabel: String {
        Calendar.current.isDateInToday(Date(timeIntervalSince1970: TimeInterval(session.endTs)))
            ? String(localized: "Last night") : spanLabel
    }
}

/// Small name-and-number pairs in a row that wraps.
struct SleepCells: View {
    let items: [(name: LocalizedStringKey, value: String)]

    init(_ items: [(name: LocalizedStringKey, value: String)]) { self.items = items }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: MovaMetrics.space2, alignment: .topLeading)],
                  alignment: .leading, spacing: MovaMetrics.space3) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    Text(item.value).font(NeoStyle.rowNumber).monospacedDigit()
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Against your usual

struct SleepStageCompare: View {
    let night: Night
    let model: SleepModel

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Against your usual", note: night.whenLabel)
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                if night.stages.asleep > 0 {
                    row(.deep, model.typicalDeepMin, NeoHills.Stage.deep.color)
                    row(.rem, model.typicalRemMin, NeoStyle.stageREM)
                    row(.light, model.typicalLightMin, NeoHills.Stage.light.color)
                } else {
                    Text("No stage data recorded for this night.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .neoBlock()
        }
    }

    private func row(_ stage: SleepStage, _ typical: Double?, _ color: Color) -> some View {
        let minutes = night.stages.minutes(stage), usual = typical.flatMap { $0 > 0 ? $0 : nil }
        let scale = max(minutes, usual ?? 0, 1) * 1.4
        let percent = SleepView.stageSharePercent(stage, night.stages)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(stage.label)
                Spacer(minLength: MovaMetrics.space2)
                Text(NeoText.duration(minutes)).monospacedDigit()
            }
            .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            NeoCompareBar(minutes / scale, usual: usual.map { $0 / scale }, color: color)
            HStack(alignment: .firstTextBaseline) {
                Text(difference(minutes, usual))
                Spacer(minLength: MovaMetrics.space2)
                Text("\(percent)% of the night")
            }
            .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stage.label): \(NeoText.duration(minutes)), \(percent) percent of the night")
        .accessibilityValue(difference(minutes, usual))
    }

    private func difference(_ minutes: Double, _ usual: Double?) -> String {
        guard let usual else { return String(localized: "Still learning your usual") }
        let off = minutes - usual, much = NeoText.duration(abs(off))
        if abs(off) < 5 { return String(localized: "About the same") }
        return off > 0 ? String(localized: "\(much) more than usual") : String(localized: "\(much) less than usual")
    }
}

// MARK: - Overnight readings

/// The body's readings for the shown night, each on its own colour.
struct SleepOvernight: View {
    let night: Night
    let respiratory: SleepModel.Metric
    /// True for the newest night, whose breathing rate may be carried from an earlier one and then says so.
    let isNewest: Bool
    /// False where the whole card is already one link.
    let links: Bool

    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempRaw = ""
    @State private var oxygenEstimates: [String: Double] = [:]

    private var dayKey: String { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs))) }

    var body: some View {
        let key = dayKey, day = repo.days.last { $0.day == key }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Overnight", note: night.whenLabel)
            VStack(spacing: SleepGrid.gap) {
                LazyVGrid(columns: SleepGrid.two, spacing: SleepGrid.gap) {
                    reading("Resting HR", day?.restingHr.map(Double.init), String(localized: "bpm"),
                            repo.chargeBaselines?.restingHR, .heart, "rhr")
                    reading("HRV", day?.avgHrv, "ms", repo.chargeBaselines?.hrv, .charge, "hrv")
                    oxygen(day)
                    breathing(day)
                }
                skin(day)
            }
        }
        // The estimate is off by default, so nothing is read unless the wearer asked for it.
        .task(id: "\(repo.refreshSeq)-\(PuffinFlags.spo2CandidateDisplayEnabled)") {
            guard PuffinFlags.spo2CandidateDisplayEnabled else { oxygenEstimates = [:]; return }
            let points = await repo.exploreSeries(key: "spo2_candidate", source: "my-whoop")
            oxygenEstimates = Dictionary(points.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        }
    }

    @ViewBuilder private func link(_ metric: String, @ViewBuilder _ tile: () -> some View) -> some View {
        if links {
            NavigationLink(value: TabRoute.metric(metric)) { tile() }.buttonStyle(LiquidPressStyle())
        } else {
            tile()
        }
    }

    private func reading(_ name: LocalizedStringKey, _ value: Double?, _ unit: String, _ state: BaselineState?,
                         _ hue: NeoHue, _ metric: String, decimals: Int = 0, carried: String? = nil) -> some View {
        // The app's own "normal for you" test: within the same band Health uses.
        let usual = state.flatMap { s in
            s.usable ? (s.baseline - VitalBands.sigmaK * Baselines.sigma(s))...(s.baseline + VitalBands.sigmaK * Baselines.sigma(s)) : nil
        }
        return link(metric) {
            NeoReadingTile(name, value: value.map { text($0, decimals) }, unit: unit,
                             note: carried ?? note(value, usual, decimals), hue: hue) {
                if let value, let usual { NeoUsualSlider(value: value, usual: usual, hue: hue) }
            }
        }
    }

    private func text(_ value: Double, _ decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).grouping(.never).locale(AppLanguage.activeLocale))
    }

    private func note(_ value: Double?, _ usual: ClosedRange<Double>?, _ decimals: Int) -> String {
        guard let value else { return String(localized: "No reading for this night") }
        guard let usual else { return String(localized: "Still learning your usual") }
        // Compared as printed, so a number never reads as outside a range it visibly sits in.
        let unit = pow(10, Double(decimals))
        let v = (value * unit).rounded(), low = (usual.lowerBound * unit).rounded(), high = (usual.upperBound * unit).rounded()
        let from = text(usual.lowerBound, decimals), to = text(usual.upperBound, decimals)
        if v > high { return String(localized: "Above usual, \(from) to \(to)") }
        if v < low { return String(localized: "Below usual, \(from) to \(to)") }
        return String(localized: "Usual \(from) to \(to)")
    }

    private func breathing(_ day: DailyMetric?) -> some View {
        reading("Breathing", isNewest ? respiratory.latest : day?.respRateBpm, String(localized: "a minute"),
                repo.chargeBaselines?.resp, .breath, "resp_rate", decimals: 1,
                carried: isNewest ? SleepModel.carriedMetricCaption(latestDay: respiratory.latestDay,
                                                                    latest: respiratory.latest) : nil)
    }

    private func oxygen(_ day: DailyMetric?) -> some View {
        let measured = day?.spo2Pct
        let estimate = measured == nil && PuffinFlags.spo2CandidateDisplayEnabled ? oxygenEstimates[dayKey] : nil
        let note = estimate != nil ? String(localized: "strap estimate (unverified)")
            : measured != nil ? String(localized: "Most adults 95 to 100")
            : Spo2EmptyCopy.caption(Spo2EmptyState.reason(
                whoopFamily: repo.activeWhoopFamilyEvidence(),
                activeIsOura: repo.activeDeviceIsOura,
                candidateDisplayOn: PuffinFlags.spo2CandidateDisplayEnabled))
        return link("spo2") {
            NeoReadingTile("Blood oxygen", value: (measured ?? estimate).map { text($0, 0) }, unit: "%", note: note,
                             hue: .oxygen) {
                if let measured { NeoUsualSlider(value: measured, usual: 95...100, hue: .oxygen) }
            }
        }
    }

    @ViewBuilder private func skin(_ day: DailyMetric?) -> some View {
        let fahrenheit = UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                                      override: temperatureRaw) == .fahrenheit
        if let reading = SkinTempDisplay.leadReading(absC: day?.skinTempC, devC: day?.skinTempDevC,
                                                     prefer: SkinTempDisplay.Kind(rawValue: skinTempRaw) ?? .absolute) {
            link("skin_temp") {
                NeoReadingTile("Skin temperature",
                                 value: SkinTempDisplay.numberString(reading.value, kind: reading.kind,
                                                                     fahrenheit: fahrenheit, decimals: 1),
                                 unit: SkinTempDisplay.unitSymbol(kind: reading.kind, fahrenheit: fahrenheit),
                                 note: reading.kind == .deviation ? String(localized: "Change from your baseline")
                                     : String(localized: "Measured at the wrist"),
                                 hue: .warm)
            }
        }
    }
}

// MARK: - Sleep quality

/// One sleep figure with its recent nights and how it compares.
struct SleepMetricTile: View {
    let name: LocalizedStringKey
    let metric: SleepModel.Metric
    var hue: NeoHue = .plain

    var body: some View {
        NeoReadingTile(name, value: metric.latest.map { "\(Int($0.rounded()))" }, unit: "%", note: note, hue: hue) {
            if metric.series.count > 1 { NeoMiniBars(metric.series.suffix(14).map { Optional($0) }, hue: .rest) }
        }
    }

    /// A value carried from an earlier night says so instead of posing as tonight's.
    private var note: String {
        if let carried = SleepModel.carriedMetricCaption(latestDay: metric.latestDay, latest: metric.latest) { return carried }
        guard let latest = metric.latest else { return String(localized: "No reading yet") }
        guard let typical = metric.typical, typical != 0 else { return String(localized: "Still learning your usual") }
        let diff = latest - typical
        return String(localized: "\(diff >= 0 ? "+" : "−")\("\(Int(abs(diff).rounded()))")\("%") vs typical")
    }
}

struct SleepQuality: View {
    let model: SleepModel

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Sleep quality")
            LazyVGrid(columns: SleepGrid.two, spacing: SleepGrid.gap) {
                SleepMetricTile(name: "Rest", metric: model.performance)
                SleepMetricTile(name: "Efficiency", metric: model.efficiency)
                SleepMetricTile(name: "Consistency", metric: model.consistency)
                SleepMetricTile(name: "Hours vs Needed", metric: model.hoursVsNeeded)
                SleepMetricTile(name: "Restorative", metric: model.restorative)
                NeoReadingTile("Sleep Debt", value: model.sleepDebt.latest.map(NeoText.duration),
                                 note: nightDetailDebtCaption(model.sleepDebt.latest), hue: .plain) {
                    if model.sleepDebt.series.count > 1 {
                        NeoMiniBars(model.sleepDebt.series.suffix(14).map { Optional($0) }, hue: .warm)
                    }
                }
            }
        }
    }
}

// MARK: - The last nights

struct SleepRecentNights: View {
    let data: AsleepDurationData
    /// Recent half against the earlier half, in hours. nil until there are enough nights.
    let change: Double?

    var body: some View {
        let points = data.points, week = lastSeven(points), known = week.compactMap(\.value)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle(isCurrent(points) ? "Last 7 nights" : "Latest 7 nights",
                              note: known.isEmpty ? "" : String(localized: "Average \(NeoText.duration(known.reduce(0, +) / Double(known.count) * 60))"))
            if points.count >= 2 {
                NeoPillars(week, hue: .rest, height: 200, topperSize: NeoTopper.size(84), format: hours) {
                    NeoTopper(mood: .asleep)
                }
                .neoBlock()
                month(points)
            } else {
                Text("Not enough nights yet.").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .neoBlock()
            }
        }
    }

    private func month(_ points: [TrendPoint]) -> some View {
        let values = points.map(\.value)
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Hours asleep").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text("Per night, trailing 30 days").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            NeoPillars(points.enumerated().map { i, point in
                NeoBar(i == 0 || i == points.count - 1 ? Self.date.string(from: point.date) : "", point.value,
                         detail: Self.date.string(from: point.date))
            }, hue: .rest, height: 130, format: hours)
            SleepCells([
                ("Shortest", hours(values.min() ?? 0) + " h"),
                ("Longest", hours(values.max() ?? 0) + " h"),
                ("Nights", "\(points.count)"),
                ("Trend", change.map { ($0 >= 0 ? "+" : "−") + hours(abs($0)) + " h" } ?? "–"),
                ("All nights, average", data.typicalTotalMin.map(NeoText.duration) ?? "–"),
            ])
        }
        .neoBlock()
    }

    private func hours(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
    }

    private func isCurrent(_ points: [TrendPoint]) -> Bool {
        points.last.map { Date().timeIntervalSince($0.date) < 2 * 86_400 } ?? true
    }

    /// Seven calendar nights ending at the newest one recorded. A night without data stays an empty slot.
    private func lastSeven(_ points: [TrendPoint]) -> [NeoBar] {
        guard let last = points.last?.date else { return [] }
        let byDate = Dictionary(points.map { ($0.date, $0.value) }, uniquingKeysWith: { _, new in new })
        return (0..<7).reversed().compactMap { back in
            Self.calendar.date(byAdding: .day, value: -back, to: last).map { day in
                NeoBar(Self.weekday.string(from: day), byDate[day], detail: Self.date.string(from: day))
            }
        }
    }

    // The points are day keys read as UTC midnights, so they must be named in UTC too.
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c
    }()
    private static let weekday = formatter("EEEEE")
    private static let date = formatter("dMMM")

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.timeZone = TimeZone(secondsFromGMT: 0)
        if template == "EEEEE" { f.dateFormat = template } else { f.setLocalizedDateFormatFromTemplate(template) }
        return f
    }
}

// MARK: - Sleep debt

struct SleepDebtBlock: View {
    let ledger: SleepDebtLedger
    let headline: String
    let sentence: String
    let balance: String

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Sleep Debt", note: String(localized: "Last 14 nights"))
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                if ledger.nightCount == 0 {
                    Text("No nights with sleep data yet. Your ledger fills in as you wear the strap to bed.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        NeoNumber(headline)
                        Text(sentence).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    bars
                    NeoKey([.init(String(localized: "Above need"), NeoHue.rest.strong),
                              .init(String(localized: "Below need"), NeoHue.warm.strong)])
                    SleepCells([("Balance", balance),
                                ("Per-night need", NeoText.duration(ledger.needMin)),
                                ("Nights", "\(ledger.nightCount)")])
                }
            }
            .neoBlock(.warm)
        }
    }

    /// Each night's distance from the need: up is more, down is less.
    private var bars: some View {
        let deltas = ledger.nights.map(\.deltaMin)
        return Canvas { ctx, size in
            let most = max(deltas.map(abs).max() ?? 1, 1), middle = size.height / 2
            let step = size.width / CGFloat(max(1, deltas.count)), bar = min(18, step * 0.66)
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: middle - 1, width: size.width, height: 2), cornerRadius: 1),
                     with: .color(NeoHue.warm.mid))
            for (i, delta) in deltas.enumerated() {
                let tall = max(4, (middle - 2) * abs(delta) / most)
                let box = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: delta >= 0 ? middle - tall : middle,
                                 width: bar, height: tall)
                ctx.fill(Path(roundedRect: box, cornerRadius: min(bar, tall) / 2),
                         with: .color(delta >= 0 ? NeoHue.rest.strong : NeoHue.warm.strong))
            }
        }
        .frame(height: 96)
        .accessibilityElement()
        .accessibilityLabel("Per-night sleep balance: \(ledger.nightCount) nights, net \(balance)")
    }
}

// MARK: - Alarms

/// The way to the alarm screen. It names no time: that screen decides whether an alarm will really go off.
struct SleepAlarmsRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: MovaMetrics.space3) {
                NeoSpot("alarm.fill", hue: .rest)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Alarms").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Text("Wake alarm and evening reminder").font(NeoStyle.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                Spacer(minLength: MovaMetrics.space2)
                Image(systemName: "chevron.right").font(NeoStyle.button)
                    .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
            }
            .neoBlock(.rest)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
