import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore

/// NOOP — Health Monitor.
/// Live heart rate hero (ChartCard with a streaming sparkline + HR-zone footer),
/// then a uniform LazyVGrid of the body's vital signs (respiratory rate, blood
/// oxygen, resting HR, HRV, skin temp) as fixed-height StatTiles, each tinted and
/// captioned with its in-range state. Re-skinned to the locked NOOP component
/// system: every surface is a NoopCard, every metric is a StatTile, every chart is
/// a ChartCard — no ad-hoc card heights or paddings.
struct HealthView: View {
    @EnvironmentObject var repo: Repository
    @EnvironmentObject var live: LiveState
    @EnvironmentObject var profile: ProfileStore
    @EnvironmentObject var model: AppModel

    // MARK: - Derived live HR

    /// HR to display: the spike-filtered median (model.bpm, #39) when available, else the reported
    /// value, else R-R-derived (the strap streams R-R even when its HR field reads 0).
    private var displayHR: Int? {
        if let hr = model.bpm, hr > 0 { return hr }
        if let hr = live.heartRate, hr > 0 { return hr }
        if let last = live.rr.last, last > 0 { return Int((60_000.0 / Double(last)).rounded()) }
        return nil
    }
    private var hasLiveHR: Bool { displayHR != nil }

    // MARK: - Body

    var body: some View {
        ScreenScaffold(title: "Health Monitor",
                       subtitle: "Live vitals, streamed from the strap.",
                       onRefresh: { await repo.refresh() }) {
            if repo.days.isEmpty && !hasLiveHR {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                    // Even with no history yet, a freshly-connected strap can be told to sync now (#364) —
                    // so the control is reachable before the screen has any data to show.
                    SyncStatusSection()
                    emptyState
                }
            } else {
                VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                    // Manual "Sync now" + honest sync status (#364). Its own view so the ~1Hz HR stream
                    // doesn't re-render it; depends on `live` (connection/backfill state) + `model`.
                    SyncStatusSection()
                    // The live HR section is its own view: it owns `live`/`profile`,
                    // so the ~1Hz HR stream re-renders only this subtree — the static
                    // vitals grid below does not re-render on each HR tick.
                    HeartRateSection()
                    // Fitness Age (weekly, computed by IntelligenceEngine and read back from the
                    // "fitness_age" metricSeries). Its own view depending only on `repo`/`profile`,
                    // so the live HR stream never re-renders it.
                    FitnessAgeSection()
                    // Vitality / Body Age (weekly, computed by IntelligenceEngine from the mortality-
                    // hazard model). Its own view depending only on repo/profile.
                    VitalitySection()
                    // Screen-5 recovery detail: the CONTRIBUTORS to today's recovery as
                    // labelled progress bars (HRV / Resting HR / Sleep / Respiratory), each
                    // scored against the on-device baseline. Depends only on `repo`.
                    RecoveryContributorsSection()
                    // The static vitals grid is its own view depending only on `repo`,
                    // so it is unaffected by live HR ticks.
                    VitalsSection()
                    // v5 skin-temperature suite: the illness "heads-up", body clock, and (opt-in) cycle
                    // awareness, each driven by a pure StrandAnalytics engine result the analytics pass
                    // computed and AppModel publishes. Its own view depending on `model` + `repo`.
                    SkinTempSection()
                    // v5 deep-links: the records logbook + the multi-device fused record, reachable
                    // from their honest Health home as drill-in rows (not their own destinations).
                    HealthHubLinksSection()
                }
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        ComingSoon(what: "No biometrics yet. Import your WHOOP export (and Apple Health if you have it) in Data Sources to fill this in.")
    }
}

// MARK: - Sync status + "Sync now" (#364)

/// Manual "Sync now" control + honest sync status, mirroring the Android Sync-now button. Its own view
/// depending only on `live` (connection + backfill state) and `model` (the BLE pass-through), so the
/// ~1Hz live HR stream never re-renders it. Honesty rules (CLAUDE.md): the button is disabled and the
/// copy explains itself when no strap is connected; while a sync runs it shows the in-progress pill +
/// the live chunk count (never a fabricated percent — total pending is unknowable from the protocol);
/// otherwise it shows when history last synced.
private struct SyncStatusSection: View {
    @EnvironmentObject var live: LiveState
    @EnvironmentObject var model: AppModel

    /// The strap link is usable for a manual offload kick (matches BLEManager.syncNow's own gate).
    private var canSync: Bool { live.connected && live.bonded && !live.backfilling }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Sync", overline: "Strap history",
                          trailing: live.connected ? (live.bonded ? "Connected" : "Pairing…") : "Offline")

            NoopCard(tint: StrandPalette.chargeColor) {
                VStack(alignment: .leading, spacing: 14) {
                    statusRow

                    Button {
                        // Reach the BLE engine's gated entry point directly (same idiom as
                        // SettingsView's `model.ble.enableWhoop5DeepData()`). BLEManager.syncNow() is the
                        // honest gate — a no-op when no strap is connected or a sync is already running.
                        model.ble.syncNow()
                    } label: {
                        Label(live.backfilling ? "Syncing…" : "Sync now",
                              systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.noopSecondary)
                    .disabled(!canSync)
                    .accessibilityLabel("Sync now")
                    .accessibilityHint(canSync
                        ? "Pulls your strap's stored history immediately, without waiting for the next automatic sync."
                        : (live.backfilling ? "A sync is already in progress." : "Connect your strap first."))

                    Text(helperText)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The status line above the button: an in-progress pill while syncing (with the live chunk count),
    /// else a last-synced read-out, else an honest "not connected".
    @ViewBuilder private var statusRow: some View {
        if live.backfilling {
            // Reuse the shared in-progress affordance so this matches every other "syncing history" surface.
            SyncingHistoryNote(chunks: live.syncChunksThisSession)
        } else if !live.connected {
            StatePill("No strap connected", tone: .neutral, showsDot: false)
        } else if let last = live.lastSyncedAt {
            HStack(spacing: 8) {
                StatePill("History synced", tone: .positive)
                Text(relativeAgo(last))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        } else {
            StatePill(live.bonded ? "Ready to sync" : "Pairing…",
                      tone: .accent, showsDot: true, pulsing: !live.bonded)
        }
    }

    private var helperText: String {
        if live.backfilling {
            return "Pulling your strap's stored history. This drains oldest-first; a deep backlog now continues automatically across passes instead of waiting between syncs."
        }
        if !live.connected {
            return "Connect your strap to sync its stored history. Until then, only imported data shows here."
        }
        if !live.bonded {
            return "Finishing the pairing handshake — Sync now becomes available once the strap is paired."
        }
        return "Syncs your strap's stored history right away, instead of waiting for the next automatic sync."
    }
}

// MARK: - Heart rate hero (live)

/// Live HR hero, split into its own view so the ~1Hz HR stream only re-renders this
/// subtree — the static vitals grid does not. Depends on `live` and `profile` only.
private struct HeartRateSection: View {
    @EnvironmentObject var live: LiveState
    @EnvironmentObject var profile: ProfileStore
    @EnvironmentObject var model: AppModel

    /// Rolling buffer of recently-streamed live HR (newest last), so the hero graph builds a real
    /// continuous time-series instead of collapsing to a 2-point flat line when the strap streams HR
    /// but little/no R-R (the #105 case — Live HR works, but the Health graph showed only 2 samples).
    /// Each sample now carries the wall-clock time it arrived so the hero renders a real time x-axis
    /// (#198 — the chart had no time axis, so an iPhone user with no hover had no time context).
    /// Capped to ~3 min @ ~1 Hz; resets when the view is recreated, which is fine for a live trace.
    @State private var hrHistory: [LiveHRSample] = []

    /// HR to display: reported value when >0, else derived from the latest R-R
    /// interval (the strap streams R-R even when its HR field reads 0).
    private var displayHR: Int? {
        if let hr = model.bpm, hr > 0 { return hr }
        if let hr = live.heartRate, hr > 0 { return hr }
        if let last = live.rr.last, last > 0 { return Int((60_000.0 / Double(last)).rounded()) }
        return nil
    }
    private var hrIsDerived: Bool { (live.heartRate ?? 0) <= 0 && !live.rr.isEmpty }

    /// HR as a fraction of HR-max (0…1).
    private func hrFraction(_ hr: Int?) -> Double {
        guard let hr = hr, profile.hrMax > 0 else { return 0 }
        return min(max(Double(hr) / Double(profile.hrMax), 0), 1)
    }

    /// Current zone 1…5 from %HR-max (WHOOP/Karvonen-style bands: 50/60/70/80/90).
    private func hrZone(_ fraction: Double) -> Int {
        switch fraction {
        case ..<0.60: return 1
        case ..<0.70: return 2
        case ..<0.80: return 3
        case ..<0.90: return 4
        default:      return 5
        }
    }

    /// A short, time-stamped HR series for the hero chart (newest last).
    /// Prefers the accumulated live-HR time-series — that's what a "live" graph should show, and it
    /// keeps growing even when the strap streams HR but sparse R-R (#105). Falls back to R-R-derived
    /// beats, then a flat line at the current HR. The R-R / flat fallbacks have no real per-sample
    /// timestamps, so we synthesise a 1 Hz trailing window ending "now" — the x-axis still reads as
    /// clock time and scrolls, matching the live buffer's behaviour (#198).
    private func hrSeries(_ hr: Int?) -> [LiveHRSample] {
        if hrHistory.count > 1 { return hrHistory }
        let beats = live.rr.suffix(60).compactMap { rr -> Double? in
            rr > 0 ? 60_000.0 / Double(rr) : nil
        }
        if beats.count > 1 { return Self.synthesiseSeries(beats) }
        if let hr = hr { return Self.synthesiseSeries([Double(hr), Double(hr)]) }
        return []
    }

    /// Wrap a bare value series in trailing 1 Hz timestamps ending at `Date()`, so the
    /// fallbacks (R-R-derived beats, flat line) chart on the same time x-axis as the live buffer.
    private static func synthesiseSeries(_ values: [Double]) -> [LiveHRSample] {
        let now = Date()
        let n = values.count
        return values.enumerated().map { i, v in
            LiveHRSample(date: now.addingTimeInterval(Double(i - (n - 1))), bpm: v)
        }
    }

    var body: some View {
        // Compute the derived live values ONCE per body pass and thread them into the
        // subviews, instead of re-evaluating heavy computed properties multiple times.
        let displayHR = self.displayHR
        let hasLiveHR = displayHR != nil
        let fraction = hrFraction(displayHR)
        let zone = hrZone(fraction)
        let series = hrSeries(displayHR)

        return VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Heart Rate", overline: "Live", trailing: hrIsDerived ? "from R-R" : nil)

            // The live HR hero floats over a Charge-world scenic backdrop (the Health screen's
            // colour world), with the card itself tinted rose — heart-rate's metric accent.
            ChartCard(
                title: "Heart Rate",
                subtitle: hrIsDerived ? "Estimated from R-R interval"
                    : (hasLiveHR ? "Streaming live" : "Awaiting strap"),
                trailing: hasLiveHR ? "\(displayHR!) bpm" : "—",
                tint: StrandPalette.metricRose
            ) {
                heroChart(displayHR: displayHR, hasLiveHR: hasLiveHR,
                          fraction: fraction, zone: zone, series: series)
            } footer: {
                ChartFooter([
                    ("Zone", hasLiveHR ? "Z\(zone)" : "—"),
                    ("% Max", hasLiveHR ? "\(Int((fraction * 100).rounded()))%" : "—"),
                    ("Max HR", "\(profile.hrMax)"),
                    ("State", hasLiveHR ? "STREAMING" : "IDLE"),
                ])
            }
            .background {
                ScenicHeroBackground(domain: .charge)
                    .clipShape(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
            }
        }
        .onChangeCompat(of: displayHR) { newHR in
            // Append each new live HR reading (with its arrival time) so the hero graph grows a
            // continuous, time-stamped series — feeding the time x-axis (#198) and the #105 trace.
            guard let v = newHR else { return }
            hrHistory.append(LiveHRSample(date: Date(), bpm: Double(v)))
            if hrHistory.count > 180 { hrHistory.removeFirst(hrHistory.count - 180) }
        }
        .onChange(of: displayHR) { newHR in
            // Append each new live HR reading (with its arrival time) so the hero graph grows a
            // continuous, time-stamped series — feeding the time x-axis (#198) and the #105 trace.
            guard let v = newHR else { return }
            hrHistory.append(LiveHRSample(date: Date(), bpm: Double(v)))
            if hrHistory.count > 180 { hrHistory.removeFirst(hrHistory.count - 180) }
        }
    }

    /// The hero chart body: a tall, time-aware HR line tinted to the current zone, with a
    /// status pill floated top-trailing. Fixed to NoopMetrics.chartHeight via ChartCard.
    private func heroChart(displayHR: Int?, hasLiveHR: Bool,
                           fraction: Double, zone: Int, series: [LiveHRSample]) -> some View {
        ZStack(alignment: .topTrailing) {
            if series.count > 1 {
                LiveTimeChart(
                    samples: series,
                    gradient: Gradient(colors: [
                        StrandPalette.hrZoneColor(max(1, zone - 1)),
                        StrandPalette.hrZoneColor(zone),
                    ])
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Live heart rate over time")
                .accessibilityValue(hasLiveHR ? "\(displayHR ?? 0) beats per minute, zone \(zone)" : "no data")
            } else {
                VStack(spacing: 8) {
                    Text(displayHR.map(String.init) ?? "—")
                        .font(StrandFont.display(72))
                        .foregroundStyle(hasLiveHR ? StrandPalette.hrZoneColor(zone) : StrandPalette.textTertiary)
                        .contentTransition(.numericText())
                        .animation(StrandMotion.interactive, value: displayHR)
                    Text("bpm").font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            StatePill("\(zoneLabel(hasLiveHR: hasLiveHR, zone: zone, fraction: fraction))",
                      tone: hasLiveHR ? .accent : .neutral,
                      showsDot: hasLiveHR,
                      pulsing: hasLiveHR)
        }
    }

    private func zoneLabel(hasLiveHR: Bool, zone: Int, fraction: Double) -> String {
        guard hasLiveHR else { return "Idle" }
        return "Zone \(zone) · \(Int((fraction * 100).rounded()))%"
    }
}

// MARK: - Live HR sample + time chart

/// One streamed live-HR reading with the wall-clock time it arrived. Carrying the time
/// (rather than a bare bpm) is what lets the hero render a real time x-axis (#198).
struct LiveHRSample: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let bpm: Double
}

/// The live HR hero chart: a zone-gradient line + soft area over a real **time** x-axis
/// (hour:minute:second), so the trace visibly scrolls as new samples arrive. Replaces the
/// axis-less Sparkline on this hero (#198) — an iPhone user has no hover, so the visible
/// clock axis is the fix. Built on Swift Charts; the rolling ~90–180 s window comes from the
/// caller's capped buffer (HeartRateSection.hrHistory).
private struct LiveTimeChart: View {
    var samples: [LiveHRSample]
    /// The gradient the line/area is stroked with (the current HR-zone band).
    var gradient: Gradient

    /// Auto-fitted y bounds with a little headroom so the trace never kisses the edges.
    private var yDomain: ClosedRange<Double> {
        let values = samples.map(\.bpm)
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        if lo == hi { return (lo - 5)...(hi + 5) }
        let pad = (hi - lo) * 0.12
        return (lo - pad)...(hi + pad)
    }

    /// A vertical gradient keyed bottom→top so the stroke colour tracks the zone band.
    private var lineGradient: LinearGradient {
        LinearGradient(gradient: gradient, startPoint: .bottom, endPoint: .top)
    }

    /// The lightest stop of the zone gradient, used to tint the area wash.
    private var areaTint: Color {
        StrandPalette.sample(stops: gradient.stops, at: 0.85)
    }

    var body: some View {
        Chart(samples) { s in
            AreaMark(
                x: .value("Time", s.date),
                y: .value("BPM", s.bpm)
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(
                LinearGradient(
                    colors: [areaTint.opacity(0.24), Color.clear],
                    startPoint: .top, endPoint: .bottom
                )
            )

            LineMark(
                x: .value("Time", s.date),
                y: .value("BPM", s.bpm)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .foregroundStyle(lineGradient)
        }
        .chartYScale(domain: yDomain)
        // catmullRom overshoots on sharp HR turns and the area fill draws unclipped — clip the
        // plot so nothing bleeds below the card (mirrors TrendChart's fix for #104).
        .chartPlotStyle { plotArea in plotArea.clipped() }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(StrandPalette.hairline.opacity(0.4))
                AxisValueLabel(format: .dateTime.hour().minute().second())
                    .foregroundStyle(StrandPalette.textTertiary)
                    .font(StrandFont.footnote)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(StrandPalette.hairline.opacity(0.4))
                AxisValueLabel().foregroundStyle(StrandPalette.textTertiary)
                    .font(StrandFont.footnote)
            }
        }
        .clipped()
    }
}

// MARK: - Vitals grid (uniform StatTiles)

/// Static vitals grid, split into its own view so it depends only on `repo` and is
/// not re-rendered by the ~1Hz live HR stream.
private struct VitalsSection: View {
    @EnvironmentObject var repo: Repository

    // Temperature display preference (D#103). Skin temp is stored in °C (absolute or a ±deviation); the
    // toggle re-labels it to °F. Display-only — banding still runs on the stored °C value.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    private var temperatureUnit: TemperatureUnit {
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        return UnitPrefs.resolveTemperature(system: system, override: temperatureRaw)
    }

    var body: some View {
        let readings = BodyVitalSigns.readings(
            sourceRows: repo.vitalMetricRows,
            temperatureUnit: temperatureUnit
        )
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Vital Signs", overline: "Latest", trailing: BodyVitalSigns.latestDayLabel(readings))
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 168), spacing: NoopMetrics.gap)],
                alignment: .leading,
                spacing: NoopMetrics.gap
            ) {
                ForEach(readings) { v in
                    // Each vital is a frosted, metric-tinted StatTile — matching Today's Key-Metrics
                    // grid. `accent` carries the metric's colour world (rose RHR, purple HRV, cyan
                    // SpO₂, amber skin temp), washing the card and tinting its spark trail to match.
                    StatTile(
                        label: "\(v.label)",
                        value: v.formattedValue ?? "—",
                        caption: v.stateCaption,
                        accent: v.accent,
                        sparkline: v.sparkline,
                        sparkColor: v.metricColor
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(v.accessibilityText)
                }
            }
            Text("Once NOOP has 14 nights of history, in-range compares each vital to your own baseline (approximate — not medical advice); until then, typical adult ranges apply.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "as of" caption sourced from the most recent imported day.
    private var vitalsAsOf: String? {
        guard let day = repo.today?.day else { return nil }
        return "as of \(day)"
    }

    /// The vitals row, built from the most recent imported day and banded against the user's
    /// OWN trailing baseline once 14 trusted nights exist (population ranges before that —
    /// `VitalBands` does the deciding; this just wires the history series in).
    private var vitals: [Vital] {
        let d = repo.today
        let todayKey = d?.day
        // History strictly before the displayed day, oldest→newest (repo.days is already
        // oldest→newest), calendar-padded so wear gaps count as missing nights (a stale
        // baseline then falls back to the population range).
        let history = repo.days.filter { row in todayKey.map { row.day < $0 } ?? true }
        func series(_ kp: (DailyMetric) -> Double?) -> [Double?] {
            VitalBands.calendarSeries(history.map { ($0.day, kp($0)) })
        }
        // Skin temp is bimodal: CSV imports store ABSOLUTE °C, the on-device pipeline a ±°C
        // DEVIATION — partition the history to the displayed value's kind and pick the matching
        // config + population fallback (±0.6 °C mirrors the illness watch's flag threshold).
        let skin = d?.skinTempDevC
        let skinResult: VitalBands.Result
        // Track which kind the displayed value is so the temperature converter applies the right rule:
        // an ABSOLUTE reading uses the full C→F formula (×9/5 + 32); a ±DEVIATION must omit the offset.
        let skinIsAbsolute = skin.map(VitalBands.isAbsoluteSkinTemp) ?? true
        if let skin {
            skinResult = VitalBands.band(
                value: skin,
                history: VitalBands.skinTempHistory(matching: skin, in: series { $0.skinTempDevC }),
                populationRange: skinIsAbsolute ? 33...36 : (-0.6)...0.6,
                cfg: skinIsAbsolute ? Baselines.metricCfg["skin_temp"]! : VitalBands.skinTempDeviationCfg)
        } else {
            skinResult = VitalBands.Result(band: .noData, basis: .population, nights: 0)
        }
        // Resolve the skin-temp label + converter once, honouring the °C/°F preference.
        let tempUnit = temperatureUnit
        let skinUnitLabel = UnitFormatter.temperatureUnit(tempUnit)
        let skinFormat: (Double) -> String = { c in
            // Strip the trailing " °C/°F" the formatter adds — `Vital.formattedValue` appends `unit`.
            let full = skinIsAbsolute
                ? UnitFormatter.temperatureFromCelsius(c, unit: tempUnit, decimals: 1)
                : UnitFormatter.temperatureDeltaFromCelsius(c, unit: tempUnit, decimals: 1)
            return full.replacingOccurrences(of: " " + skinUnitLabel, with: "")
        }
        return [
            Vital(key: "resp", label: "Resp Rate", unit: "rpm",
                  value: d?.respRateBpm, format: { String(format: "%.1f", $0) },
                  banding: VitalBands.band(value: d?.respRateBpm, history: series { $0.respRateBpm },
                                           populationRange: 12...20, cfg: Baselines.respCfg),
                  metricColor: StrandPalette.metricCyan),
            Vital(key: "spo2", label: "Blood O₂", unit: "%",
                  value: d?.spo2Pct, format: { String(format: "%.0f", $0) },
                  // Population-only on purpose: an absolute <95% floor is meaningful regardless
                  // of personal baseline (no "spo2" MetricCfg exists).
                  banding: VitalBands.band(value: d?.spo2Pct, history: [],
                                           populationRange: 95...100, cfg: nil),
                  metricColor: StrandPalette.metricCyan),
            Vital(key: "rhr", label: "Resting HR", unit: "bpm",
                  value: d?.restingHr.map(Double.init), format: { String(Int($0.rounded())) },
                  banding: VitalBands.band(value: d?.restingHr.map(Double.init),
                                           history: series { $0.restingHr.map(Double.init) },
                                           populationRange: 40...60, cfg: Baselines.restingHRCfg),
                  metricColor: StrandPalette.metricRose),
            Vital(key: "hrv", label: "HRV", unit: "ms",
                  value: d?.avgHrv, format: { String(Int($0.rounded())) },
                  banding: VitalBands.band(value: d?.avgHrv, history: series { $0.avgHrv },
                                           populationRange: 40...120, cfg: Baselines.hrvCfg),
                  metricColor: StrandPalette.metricPurple),
            Vital(key: "skin", label: "Skin Temp", unit: skinUnitLabel,
                  value: skin, format: skinFormat,
                  banding: skinResult, metricColor: StrandPalette.metricAmber),
        ]
    }
}

// MARK: - Skin-temperature suite (v5: illness heads-up · body clock · cycle awareness)

private struct Vital: Identifiable {
    let key: String
    let label: String
    let unit: String
    let value: Double?
    let format: (Double) -> String
    /// Personal-baseline banding (population fallback until 14 trusted nights).
    let banding: VitalBands.Result
    /// The metric's category colour (used only when in range).
    let metricColor: Color

    var id: String { key }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Skin temperature", overline: "From your nightly sensor")

    /// Colour communicates state: in-range = the metric's category colour,
    /// out-of-range = warning amber, no data = tertiary.
    var accent: Color {
        switch banding.band {
        case .noData:     return StrandPalette.textTertiary
        case .inRange:    return metricColor
        case .outOfRange: return StrandPalette.statusWarning
        }
    }

    /// The in-range caption that stands in for a StatePill inside the fixed-height tile
    /// (keeps the row pixel-uniform). The wording says which yardstick judged it: your own
    /// baseline vs the typical adult range. String(localized:) — StatTile's caption is a
    /// plain String rendered via Text(String), which never consults the catalog on its own.
    var stateCaption: String {
        switch (banding.band, banding.basis) {
        case (.noData, _):               return String(localized: "No data")
        case (.inRange, .personal):      return String(localized: "In your range")
        case (.outOfRange, .personal):   return String(localized: "Off your baseline")
        case (.inRange, .population):    return String(localized: "In typical range")
        case (.outOfRange, .population): return String(localized: "Outside typical range")
        }
    }

    var accessibilityText: String {
        guard let v = formattedValue else { return "\(label): no data" }
        return "\(label): \(v), \(stateCaption)"
    }
}

// MARK: - Preview

#if DEBUG
#Preview("Health Monitor") {
    let repo = Repository(deviceId: "preview")
    repo.days = [
        DailyMetric(
            day: "2026-06-06",
            totalSleepMin: 462, efficiency: 92,
            deepMin: 96, remMin: 108, lightMin: 240, disturbances: 7,
            restingHr: 52, avgHrv: 74, recovery: 81, strain: 11.4,
            exerciseCount: 1,
            spo2Pct: 97, skinTempDevC: 34.2, respRateBpm: 14.6
        )
    ]
    repo.loaded = true

    let live = LiveState()
    live.connected = true
    live.bonded = true
    live.heartRate = 132
    live.rr = [455, 460, 448, 470, 452, 461, 449, 458, 463, 451]

    return HealthView()
        .environmentObject(repo)
        .environmentObject(live)
        .environmentObject(ProfileStore())
        .environmentObject(AppModel())
        .environmentObject(NavRouter())
        .frame(width: 900, height: 760)
        .preferredColorScheme(.dark)
}

/// Deterministic render target for `--demo-screen fitnessage` (pair with `--demo-seed` to populate the
/// weekly value). Shows the REAL `FitnessAgeSection` on the production scaffold, so a screenshot matches
/// what ships. Reads the same injected `repo`/`profile` environment objects as the live app.
struct FitnessAgeDemoScreen: View {
    var body: some View {
        ScreenScaffold(title: "Health Monitor", subtitle: "Fitness Age", onRefresh: {}) {
            FitnessAgeSection()
        }
    }
}

/// Deterministic render target for `--demo-screen vitality` (pair with `--demo-seed`).
struct VitalityDemoScreen: View {
    var body: some View {
        ScreenScaffold(title: "Health Monitor", subtitle: "Vitality", onRefresh: {}) {
            VitalitySection()
        }
    }
}
#endif
