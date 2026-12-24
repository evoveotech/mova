import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopProtocol

// MARK: - Live: the hero

/// The character, the live heart rate, and the last stretch of it as capsules. Every part that moves with
/// the heart rate is its own small view, so the scene is not redrawn once a second.
struct LiveHero: View {
    let name: String
    let caption: String
    let status: String
    let statusHue: NeoHue
    let syncing: String?
    let showsTrace: Bool
    let workout: AppModel.ActiveWorkout?

    var body: some View {
        VStack(spacing: 0) {
            LiveScene(mood: workout == nil ? .steady : .train)
                .overlay(alignment: .topTrailing) {
                    VStack(alignment: .trailing, spacing: 6) {
                        LivePill(text: status, hue: statusHue)
                        if let syncing { LivePill(text: syncing, hue: .oxygen) }
                    }
                    .padding(MovaMetrics.space3)
                }
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(alignment: .bottom, spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary).lineLimit(2)
                        LiveHeartNumber()
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        if let workout { LiveElapsed(workout: workout) }
                        LiveZoneLabel(large: workout == nil)
                    }
                    .padding(.bottom, MovaMetrics.space2)
                }
                if let workout {
                    LiveWorkoutTrace(workout: workout)
                } else if showsTrace {
                    LiveRecentTrace()
                }
                if !caption.isEmpty {
                    Text(caption).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(EdgeInsets(top: 14, leading: 18, bottom: 18, trailing: 18))
        }
        .background(NeoHue.plain.pale)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }
}

/// The chosen character in its little world.
struct LiveScene: View {
    let mood: CharacterMood
    var height: CGFloat = 214
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        CharacterScene(character: character, pose: .named(mood, for: character), mood: mood,
                       height: height, characterWidth: height * 226 / 214)
    }
}

struct LivePill: View {
    let text: String
    let hue: NeoHue

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(hue.strong).frame(width: 9, height: 9)
            Text(text).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
        }
        .padding(.horizontal, MovaMetrics.space3)
        .padding(.vertical, 7)
        .background(NeoHue.plain.pale, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// The live beats per minute, alone in its own view.
struct LiveHeartNumber: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(model.bpm.map(String.init) ?? "–").font(NeoStyle.heroNumber).monospacedDigit()
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.25), value: model.bpm)
            Text("bpm").font(NeoStyle.cardTitle)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.bpm.map { Text("Heart rate \($0) beats per minute") } ?? Text("No live heart rate"))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct LiveZoneLabel: View {
    @EnvironmentObject private var model: AppModel
    let large: Bool

    var body: some View {
        if let bpm = model.bpm {
            let zone = model.profile.hrZoneSet.zoneNumber(forBPM: Double(bpm))
            if large, zone > 0 {
                Text(WorkoutZone.name(zone)).font(NeoStyle.number).foregroundStyle(StrandPalette.textPrimary)
                Text("Zone \(zone)").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            } else {
                Text(zone > 0 ? String(localized: "\(WorkoutZone.name(zone)) zone") : WorkoutZone.name(0))
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }
}

/// The workout clock. The system draws the running seconds, so nothing here ticks.
struct LiveElapsed: View {
    let workout: AppModel.ActiveWorkout
    var font: Font = NeoStyle.tileNumber

    var body: some View {
        Group {
            if workout.isPaused {
                Text(ActiveWorkoutClock.clock(Int(workout.elapsed())))
            } else {
                Text(workout.start.addingTimeInterval(workout.pausedDuration), style: .timer)
            }
        }
        .font(font)
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .foregroundStyle(StrandPalette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityLabel(Text("Elapsed time"))
        .accessibilityValue(Text(ActiveWorkoutClock.clock(Int(workout.elapsed()))))
    }
}

// MARK: - Live: heart rate capsules

/// The workout so far as low to high capsules.
struct LiveWorkoutTrace: View {
    let workout: AppModel.ActiveWorkout
    @State private var spans: [NeoCapsules.Span?] = []

    /// Every new second at first, then every fifth, so a long workout is not re-read each second.
    private var beat: Int {
        let n = workout.samples.count
        return n < 30 ? n : 30 + n / 5
    }

    var body: some View {
        Group {
            if spans.contains(where: { $0 != nil }) {
                NeoCapsules(spans, baseline: workout.avgHr > 0 ? Double(workout.avgHr) : nil, axis: axis,
                              height: 118, accessibilityLabel: spoken)
            } else {
                Text("Waiting for heart rate").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .onAppear { spans = Self.spans(workout.samples, slots: 18) }
        .onChange(of: beat) { spans = Self.spans(workout.samples, slots: 18) }
    }

    private var axis: [String] {
        let ends = [String(localized: "Start"), String(localized: "Now")]
        guard let first = workout.samples.first, let last = workout.samples.last else { return ends }
        let minutes = (last.ts - first.ts) / 60
        guard minutes >= 6 else { return ends }
        return [ends[0], String(localized: "\(minutes / 3) min"), String(localized: "\(minutes * 2 / 3) min"), ends[1]]
    }

    private var spoken: String {
        let low = spans.compactMap { $0?.low }.min() ?? 0, high = spans.compactMap { $0?.high }.max() ?? 0
        return String(localized: "Heart rate this workout, from \(Int(low)) to \(Int(high)) beats per minute, average \(workout.avgHr)")
    }

    static func spans(_ samples: [HRSample], slots: Int) -> [NeoCapsules.Span?] {
        guard let first = samples.first, let last = samples.last else { return [] }
        let length = max(1, last.ts - first.ts + 1)
        var low = [Int](repeating: .max, count: slots), high = [Int](repeating: 0, count: slots)
        for sample in samples {
            let i = min(slots - 1, max(0, (sample.ts - first.ts) * slots / length))
            low[i] = min(low[i], sample.bpm)
            high[i] = max(high[i], sample.bpm)
        }
        return (0..<slots).map { high[$0] > 0 ? .init(Double(low[$0]), Double(high[$0])) : nil }
    }
}

/// The last readings since this page opened. Nothing is stored; a dropped link clears it.
private struct LiveRecentTrace: View {
    @EnvironmentObject private var model: AppModel
    @State private var recent: [Int] = []

    var body: some View {
        Group {
            if recent.count >= 2 {
                let steps = zip(recent, recent.dropFirst()).map { NeoCapsules.Span(Double($0), Double($1)) }
                NeoCapsules([NeoCapsules.Span?](repeating: nil, count: 24 - steps.count) + steps,
                              axis: [String(localized: "Earlier"), String(localized: "Now")], height: 118,
                              accessibilityLabel: String(localized: "Recent heart rate, from \(recent.min() ?? 0) to \(recent.max() ?? 0) beats per minute"))
            } else {
                Text("Waiting for heart rate").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .onAppear { add(model.bpm) }
        .onChange(of: model.bpm) { _, bpm in add(bpm) }
    }

    private func add(_ bpm: Int?) {
        guard let bpm else { recent = []; return }
        recent = Array((recent + [bpm]).suffix(25))
    }
}

// MARK: - Live: the workout's figures

/// Effort, average and calories, then time in each zone. The same calculations the saved workout uses.
struct LiveWorkoutFigures: View {
    @EnvironmentObject private var model: AppModel
    let workout: AppModel.ActiveWorkout
    let effortScale: EffortScale
    @State private var seconds: [Double] = []
    @State private var kcal: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.rowSpacing) {
                NeoFact("Effort", value: workout.samples.isEmpty ? nil
                            : UnitFormatter.effortDisplay(workout.liveStrain, scale: effortScale), hue: .effort)
                    .accessibilityHint(Text("of \(UnitFormatter.effortScaleMax(effortScale))"))
                NeoFact("Average", value: workout.avgHr > 0 ? "\(workout.avgHr)" : nil,
                          unit: String(localized: "bpm"), hue: .heart)
                NeoFact("Burned", value: kcal.map { "\(Int($0.rounded()))" }, unit: String(localized: "kcal"), hue: .warm)
            }
            NeoSectionTitle("Time in each zone") {
                if workout.peakHr > 0 { Text("Highest \(workout.peakHr) bpm") }
            }
            WorkoutZoneBars(rows: (1...5).map { zone in
                let s = seconds.count == 5 ? seconds[zone - 1] : 0
                return .init(zone: zone, amount: s, value: Self.short(s))
            }, note: bandNote)
        }
        .onAppear(perform: refresh)
        .onChange(of: workout.samples.count / 5) { refresh() }
    }

    /// The live zone's own limits, or how to reach the first one.
    private var bandNote: String {
        let set = model.profile.hrZoneSet, zone = model.bpm.map { set.zoneNumber(forBPM: Double($0)) } ?? 0
        guard let band = set.zones.first(where: { $0.number == zone }) else {
            return String(localized: "Warming up. Keep moving to climb into Zone 1.")
        }
        return String(localized: "Zone \(zone): \(Int(band.lower))-\(Int(band.upper)) bpm (\(Int(band.lowerPct * 100))-\(Int(band.upperPct * 100))% max HR)")
    }

    private static func short(_ seconds: Double) -> String {
        seconds < 60 ? String(localized: "\(Int(seconds))s") : NeoText.duration((seconds / 60).rounded(.down))
    }

    private func refresh() {
        let samples = workout.samples, profile = model.profile
        seconds = HRZones.timeInZone(samples, zoneSet: profile.hrZoneSet).seconds
        guard samples.count >= 2 else { kcal = nil; return }
        let person = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm,
                                 age: Double(profile.age), sex: profile.sex)
        let resting = model.repo.today?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
        let burned = Calories.estimateBoutCalories(samples, profile: person, hrmax: Double(profile.hrMax),
                                                   restingHR: resting).0
        kcal = burned > 0 ? burned : nil
    }
}

// MARK: - Live: blocks

/// A message with a round icon, on its own colour: a warning, a tip, or the way back to a connection.
struct LiveNotice<Extra: View>: View {
    let symbol: String
    let hue: NeoHue
    let title: String
    let detail: String
    let extra: Extra

    init(_ symbol: String, hue: NeoHue, title: String, detail: String, @ViewBuilder extra: () -> Extra) {
        self.symbol = symbol
        self.hue = hue
        self.title = title
        self.detail = detail
        self.extra = extra()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: MovaMetrics.space3) {
                NeoSpot(symbol, hue: hue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    Text(detail).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            extra
        }
        .neoBlock(hue)
    }
}

extension LiveNotice where Extra == EmptyView {
    init(_ symbol: String, hue: NeoHue, title: String, detail: String) {
        self.init(symbol, hue: hue, title: title, detail: detail) { EmptyView() }
    }
}

/// A row of the white blocks: round icon, name, what it means, and the reading at the right.
struct LiveRow: View {
    let symbol: String
    let hue: NeoHue
    let title: String
    let detail: String
    let value: String?

    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            NeoSpot(symbol, hue: hue, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text(detail).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: MovaMetrics.space2)
            if let value {
                Text(value).font(NeoStyle.rowNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.trailing).lineLimit(2).minimumScaleFactor(0.7)
            }
        }
        .padding(.vertical, MovaMetrics.space2)
        .accessibilityElement(children: .combine)
    }
}

/// A small grey pill button inside a white block.
struct LiveSmallButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.button)
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, MovaMetrics.space4)
            .frame(minHeight: NeoStyle.minHitTarget)
            .background(NeoStyle.track, in: Capsule())
            .contentShape(Capsule())
            .opacity(!isEnabled ? StrandPalette.disabledOpacity : configuration.isPressed ? 0.75 : 1)
    }
}
