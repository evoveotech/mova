import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - The weekly ages, on Health and on their own page

/// The week's figures in words, worked out once for both places that show them.
@MainActor
struct FitnessAgeFigures {
    let age: Double
    let yours: Int
    let bound: String
    let line: String

    init(age: Double, yours: Int) {
        self.age = age
        self.yours = yours
        bound = fitnessAgeBoundSymbol(age)
        let delta = Double(yours) - age
        line = FitnessAgeReading.deltaLine(years: Int(abs(delta).rounded()), younger: delta >= 0, bound: bound)
    }

    var shown: String { "\(bound)\(Int(age.rounded()))" }
    static var band: Double { FitnessAgeEngine.displayBandYears }
}

func fitnessAgeMetric(_ key: String) -> MetricDescriptor? {
    MetricCatalog.all.first { $0.key == key && $0.source == "my-whoop" }
}

/// Opens a metric's full trend, or shows nothing when the catalogue has none.
struct FitnessAgeTrendLink<Label: View>: View {
    let key: String
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let metric = fitnessAgeMetric(key) {
            NavigationLink { MetricDetailView(metric: metric) } label: { label() }
                .buttonStyle(SettingsPressStyle())
        }
    }
}

/// Health's "Your ages": the short version, with the page behind it.
struct HealthAges: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var fitness = FitnessAgeReading()
    @State private var vitality = VitalityReading()
    @State private var loaded = false
    @State private var showsSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Your ages", note: String(localized: "Weekly"))
            if let age = fitness.age {
                ageBlock(FitnessAgeFigures(age: age, yours: profile.age))
            } else if !loaded {
                ComingSoon(what: "Reading your Fitness Age…", symbol: "figure.run")
            } else {
                FitnessAgeChecklist(leads: true) { await load() }
            }
            if vitality.vitality != nil, vitality.bodyAge != nil {
                NavigationLink { FitnessAgePage() } label: { FitnessAgeVitality(reading: vitality, hue: .rest) }
                    .buttonStyle(LiquidPressStyle())
            } else {
                ComingSoon(what: loaded ? "A few more days and we can show your Vitality." : "Reading your Vitality…")
            }
            if fitness.age != nil { accuracy }
        }
        .task(id: repo.refreshSeq) { await load() }
        .sheet(isPresented: $showsSettings) { FitnessAgeProfile() }
    }

    private func load() async {
        fitness = await FitnessAgeReading.load(repo)
        vitality = await VitalityReading.load(repo)
        loaded = true
    }

    private func ageBlock(_ f: FitnessAgeFigures) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space1) {
            NavigationLink { FitnessAgePage() } label: {
                VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                    HealthEnds {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Fitness age").font(NeoStyle.name)
                            Text(f.shown).font(.system(size: 64, weight: .semibold)).monospacedDigit()
                        }
                    } trailing: {
                        if let vo2 = fitness.vo2max {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text("VO₂ max").font(NeoStyle.name)
                                Text(String(format: "%.0f", vo2)).font(NeoStyle.blockNumber).monospacedDigit()
                                Text("ml/kg/min").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                    }
                    HealthWords(f.line, font: NeoStyle.body)
                    FitnessAgeRail(fitness: f.age, body: vitality.bodyAge, yours: Double(f.yours))
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens fitness age and vitality")
            if !f.bound.isEmpty, fitness.vo2max != nil {
                HealthWords(String(localized: "Fitness Age stops here. VO₂max keeps moving."))
            }
            HealthEnds(alignment: .center) {
                FitnessAgeTrendLink(key: "fitness_age") { HealthGo(String(localized: "See the trend")) }
            } trailing: {
                if fitness.vo2max != nil {
                    Text("\(String(localized: "On-device")), \(vo2MaxEstimatorDisplayName(fitness.vo2maxEstimator))")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            HealthWords(String(localized: "± \(Int(FitnessAgeFigures.band)) yr. A fitness comparison, not a biological age."))
        }
        .neoBlock(.charge)
    }

    private var accuracy: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink { FitnessAgePage(opensAtChecklist: true) } label: {
                HealthEnds(alignment: .center) { HealthGo(String(localized: "How accurate is this?")) } trailing: {
                    HealthTag(FitnessAgeChecklist.word(
                        FitnessAgeReading.readiness(days: repo.days, profile: profile).confidence),
                              fill: NeoHue.charge.pale)
                }
                .contentShape(Rectangle())
            }
            if profile.waistCm <= 0 {
                Rectangle().fill(NeoStyle.track).frame(height: 1)
                Button { showsSettings = true } label: {
                    HealthGo(String(localized: "Add your waist for a more accurate VO₂max"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityHint("Opens Settings to add your waist measurement")
            }
        }
        .buttonStyle(SettingsPressStyle())
        .padding(.vertical, MovaMetrics.space1)
        .padding(.horizontal, NeoStyle.blockPadding)
        .neoBlock(radius: NeoStyle.cardRadius, padding: 0)
    }
}

/// Three ages on one line, the character standing on the fitness age.
struct FitnessAgeRail: View {
    let fitness: Double
    /// Body Age, when there is one.
    let other: Double?
    let yours: Double

    init(fitness: Double, body other: Double?, yours: Double) {
        self.fitness = fitness
        self.other = other
        self.yours = yours
    }

    private struct Mark: Identifiable {
        let id: String
        let name: String
        let age: Double
        let color: Color
        let ink: Color
        let size: CGFloat
    }

    private var marks: [Mark] {
        [
            Mark(id: "you", name: String(localized: "You"), age: yours, color: StrandPalette.textPrimary,
                 ink: StrandPalette.surfaceRaised, size: 30),
            other.map { Mark(id: "body", name: String(localized: "Body"), age: $0, color: NeoHue.rest.solid,
                             ink: .white, size: 30) },
            Mark(id: "fitness", name: String(localized: "Fitness"), age: fitness, color: NeoHue.charge.solid,
                 ink: .white, size: 38)
        ].compactMap { $0 }
    }

    var body: some View {
        let band = FitnessAgeFigures.band, marks = marks
        let ages = marks.map(\.age)
        let low = min(fitness - band, ages.min() ?? 0) - 1, high = max(fitness + band, ages.max() ?? 1) + 1
        let goose = NeoTopper.size(98)
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geo in
                let w = geo.size.width, inset: CGFloat = 19
                let at = { (age: Double) -> CGFloat in inset + (w - inset * 2) * NeoGraph.fraction(age, in: low...high) }
                let labels = HealthLayout.spread(marks.map { at($0.age) }, gap: 54, width: w)
                ZStack(alignment: .topLeading) {
                    NeoTopper(mood: .ready).frame(width: goose.width, height: goose.height)
                        .offset(x: min(w - goose.width, max(0, at(fitness) - goose.width / 2)), y: 0)
                    Capsule().fill(NeoStyle.trackOnHue).frame(width: w, height: 28)
                        .offset(y: goose.height + 2)
                    Capsule().fill(NeoHue.charge.mid)
                        .frame(width: at(fitness + band) - at(fitness - band), height: 28)
                        .offset(x: at(fitness - band), y: goose.height + 2)
                    ForEach(Array(marks.enumerated()), id: \.element.id) { i, mark in
                        Text("\(Int(mark.age.rounded()))").font(NeoStyle.name).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .foregroundStyle(mark.ink)
                            .frame(width: mark.size, height: mark.size)
                            .background(mark.color, in: Circle())
                            .position(x: at(mark.age), y: goose.height + 16)
                        Text(mark.name).font(NeoStyle.unit).lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .frame(width: 54)
                            .position(x: labels[i], y: goose.height + 48)
                    }
                }
            }
            .frame(height: goose.height + 62)
            HealthWords(String(localized: "The blue band is the \(Int(band)) year margin"))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marks.reversed().map { "\($0.name) \(Int($0.age.rounded()))" }.joined(separator: ", "))
    }
}

/// Vitality and Body Age, with what is helping and what is not.
struct FitnessAgeVitality: View {
    let reading: VitalityReading
    let hue: NeoHue
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        let score = reading.vitality ?? 0, age = reading.bodyAge ?? 0
        let delta = Double(profile.age) - age
        let moved = VitalityReading.contributions(days: repo.days, age: profile.age).sorted { $0.lnHazard < $1.lnHazard }
        let best = moved.first.flatMap { $0.lnHazard < 0 ? $0.label : nil }
        let worst = moved.last.flatMap { $0.lnHazard > 0 ? $0.label : nil }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HealthEnds {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Vitality").font(NeoStyle.name)
                    NeoNumber("\(Int(score.rounded()))", unit: String(localized: "of 100"), font: NeoStyle.heroNumber)
                }
            } trailing: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Body age").font(NeoStyle.name)
                    NeoNumber("\(Int(age.rounded()))")
                    Text(VitalityReading.deltaLine(yrs: Int(abs(delta).rounded()), younger: delta >= 0))
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            HealthSegments(fraction: score / 100, color: hue.strong, height: 32)
            if best != nil || worst != nil {
                HealthPair {
                    if let best { tile("Helping most", best, dot: NeoHue.charge.strong) }
                    if let worst { tile("Holding you back", worst, dot: NeoHue.effort.strong) }
                }
            }
            HealthWords(String(localized: "A wellness estimate from your habits, not a clinical biological age."))
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .neoBlock(hue)
        .accessibilityElement(children: .combine)
    }

    private func tile(_ title: LocalizedStringKey, _ value: String, dot: Color) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space1) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 11, height: 11)
                Text(title).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            Text(value).font(NeoStyle.name).multilineTextAlignment(.leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(MovaMetrics.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
    }
}

/// What the weekly age is built from, what is still missing, and the button that works it out again now.
struct FitnessAgeChecklist: View {
    /// Opens with how many nights are still needed; only for when there is no number yet.
    let leads: Bool
    let reload: () async -> Void
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var refreshing = false
    @State private var showsSettings = false

    init(leads: Bool, reload: @escaping () async -> Void) { self.leads = leads; self.reload = reload }

    static func word(_ confidence: FitnessAgeConfidence) -> String {
        switch confidence {
        case .ready:    return String(localized: "Ready")
        case .estimate: return String(localized: "Estimate (partial data)")
        case .notReady: return String(localized: "Not enough data yet")
        }
    }

    var body: some View {
        let readiness = FitnessAgeReading.readiness(days: repo.days, profile: profile)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space2) {
                HealthTag(Self.word(readiness.confidence),
                          fill: readiness.confidence == .ready ? StrandPalette.textPrimary : NeoHue.warm.pale,
                          ink: readiness.confidence == .ready ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                Spacer(minLength: 0)
                Button(action: refresh) {
                    Group {
                        if refreshing { ProgressView() } else {
                            Image(systemName: "arrow.clockwise").font(NeoStyle.button)
                                .foregroundStyle(StrandPalette.textPrimary)
                        }
                    }
                    .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                    .background(NeoStyle.track, in: Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(SettingsPressStyle())
                .disabled(refreshing)
                .accessibilityLabel("Refresh Fitness Age now")
            }
            if leads {
                HealthWords(fitnessReadyLeadCopy(rhrDays: repo.days.suffix(7).compactMap { $0.restingHr }.count,
                                                 hasAge: profile.age > 0, hasSex: !profile.sex.isEmpty),
                            font: NeoStyle.bodyStrong, color: StrandPalette.textPrimary)
            }
            group("Drives your Fitness Age", readiness.items.filter { $0.role == .drivesAge })
            group("Sharpens your VO₂max", readiness.items.filter { $0.role == .unlocksVO2max })
            Rectangle().fill(NeoStyle.track).frame(height: 1)
            HealthWords(String(localized: "Built from published methods (Nes/HUNT) on \(Platform.deviceNounPhrase). It's a fitness comparison against an average peer your age, not a biological or medical age."))
        }
        .neoBlock()
        .sheet(isPresented: $showsSettings) { FitnessAgeProfile() }
    }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            _ = await intelligence.recomputeFitnessAgeOnly()
            await reload()
            refreshing = false
        }
    }

    @ViewBuilder private func group(_ title: LocalizedStringKey, _ items: [FitnessReadinessItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items, id: \.key) { row($0) }
            }
        }
    }

    private func row(_ item: FitnessReadinessItem) -> some View {
        // Nights and activity only come from wearing the strap, so those get no button.
        let fixable = item.status != .satisfied && ["age", "sex", "bodyMetrics", "waist"].contains(item.key)
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space3))
        return layout {
            HStack(spacing: MovaMetrics.space3) {
                mark(item.status)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.label).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Text(item.detail.replacingOccurrences(of: " - ", with: ", ")).font(NeoStyle.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(word(item.status))
            if fixable {
                Button("Fix in Settings") { showsSettings = true }
                    .buttonStyle(SettingsButtonStyle(tone: .grey, wide: false))
                    .accessibilityLabel("\(item.label): \(item.detail). Fix in Settings.")
            }
        }
        .frame(minHeight: 52)
    }

    private func mark(_ status: FitnessReadinessStatus) -> some View {
        let symbol = status == .satisfied ? "checkmark" : status == .partial ? "exclamationmark" : "plus"
        let fill = status == .satisfied ? NeoHue.charge.solid : status == .partial ? NeoHue.warm.mid : NeoStyle.track
        return Image(systemName: symbol).font(NeoStyle.unit)
            .foregroundStyle(status == .satisfied ? Color.white : StrandPalette.textPrimary)
            .frame(width: 32, height: 32)
            .background(fill, in: Circle())
            .accessibilityHidden(true)
    }

    private func word(_ status: FitnessReadinessStatus) -> String {
        switch status {
        case .satisfied: return String(localized: "ready")
        case .partial:   return String(localized: "partial")
        case .missing:   return String(localized: "missing")
        }
    }
}

/// The profile page of Settings, where age, sex, height, weight and waist are set.
struct FitnessAgeProfile: View {
    var body: some View { NavigationStack { SettingsView(section: .you) } }
}
