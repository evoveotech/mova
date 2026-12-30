import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA Fitness age

struct FitnessAgePage: View {
    /// Set by "How accurate is this?", which wants the list at the foot of the page.
    var opensAtChecklist = false
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var fitness = FitnessAgeReading()
    @State private var vitality = VitalityReading()
    @State private var loaded = false
    @State private var showsSettings = false

    var body: some View {
        ScrollViewReader { proxy in
            ScreenScaffold(title: "Fitness age", subtitle: "Worked out on your iPhone, updated weekly.",
                           onRefresh: { await repo.refresh() }) {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    if let age = fitness.age {
                        hero(FitnessAgeFigures(age: age, yours: profile.age))
                    } else if !loaded {
                        ComingSoon(what: "Reading your Fitness Age…", symbol: "figure.run")
                    } else {
                        FitnessAgeChecklist(leads: true) { await load() }
                    }
                    if let vo2 = fitness.vo2max { vo2Block(vo2) }
                    if fitness.weeks.count > 1 { weeks }
                    vitalityPart
                    if fitness.age != nil {
                        NeoSectionTitle("How accurate is this?").id("checklist")
                        FitnessAgeChecklist(leads: false) { await load() }
                    }
                }
            }
            .task(id: repo.refreshSeq) {
                let first = !loaded
                await load()
                guard first, opensAtChecklist else { return }
                // One turn for the loaded blocks to take their places.
                try? await Task.sleep(nanoseconds: 150_000_000)
                withAnimation { proxy.scrollTo("checklist", anchor: .top) }
            }
        }
        .sheet(isPresented: $showsSettings) { FitnessAgeProfile() }
    }

    private func load() async {
        fitness = await FitnessAgeReading.load(repo)
        vitality = await VitalityReading.load(repo)
        loaded = true
    }

    private func hero(_ f: FitnessAgeFigures) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space1) {
            HealthEnds {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(f.shown).font(.system(size: 76, weight: .semibold)).monospacedDigit()
                    Text("years").font(NeoStyle.tileNumber)
                }
                .lineLimit(1).minimumScaleFactor(0.5)
            } trailing: {
                HealthTag(weekName, fill: .white, ink: NeoStyle.onScene)
            }
            Text(f.line).font(NeoStyle.cardTitle).fixedSize(horizontal: false, vertical: true)
            FitnessAgeRuler(age: f.age, yours: f.yours)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Fitness age \(f.shown), your age \(f.yours)")
            HealthWords(String(localized: "± \(Int(FitnessAgeFigures.band)) years, the pale band. A fitness comparison, not a biological age."),
                        color: NeoStyle.onSceneSoft)
            if !f.bound.isEmpty, fitness.vo2max != nil {
                HealthWords(String(localized: "Fitness Age stops here. VO₂max keeps moving."), color: NeoStyle.onSceneSoft)
            }
        }
        .foregroundStyle(NeoStyle.onScene)
        .padding(NeoStyle.blockPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoStyle.scene(.party).sky,
                    in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }

    /// A stored week is named by a Saturday, so one less than a week old is the newest there can be.
    private var weekName: String {
        guard let day = fitness.weeks.last?.day else { return String(localized: "Weekly") }
        let weekAgo = Repository.localDayKey(Date().addingTimeInterval(-7 * 86_400))
        return day > weekAgo ? String(localized: "This week") : BodyVitalReading.dayLabel(day)
    }

    private func vo2Block(_ vo2: Double) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            FitnessAgeTrendLink(key: "vo2max_est") {
                HStack(spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("VO₂ max").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        NeoNumber(String(format: "%.0f", vo2), unit: "ml/kg/min")
                        HealthWords("\(String(localized: "On-device")), \(vo2MaxEstimatorDisplayName(fitness.vo2maxEstimator))")
                    }
                    Image(systemName: "chevron.right").font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                        .background(StrandPalette.surfaceRaised, in: Circle())
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the full trend")
            }
            if profile.waistCm <= 0 {
                Button { showsSettings = true } label: {
                    HStack {
                        Text("Add your waist for a more accurate VO₂max").font(NeoStyle.name)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: MovaMetrics.space2)
                        Image(systemName: "chevron.right").font(NeoStyle.unit).accessibilityHidden(true)
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, MovaMetrics.space2)
                    .frame(minHeight: 48)
                    .background(StrandPalette.surfaceRaised,
                                in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
                }
                .buttonStyle(SettingsPressStyle())
                .accessibilityHint("Opens Settings to add your waist measurement")
            }
        }
        .neoBlock(.oxygen)
    }

    @ViewBuilder private var weeks: some View {
        let shown = Array(fitness.weeks.suffix(8)), last = shown.count - 1
        let bars = shown.enumerated().map { i, week in
            let name = BodyVitalReading.dayLabel(week.day)
            return NeoBar(i == last || i == 0 || (i == last / 2 && last > 3) ? name : "", week.value, detail: name)
        }
        NeoSectionTitle("Week by week") {
            FitnessAgeTrendLink(key: "fitness_age") {
                Text("See full trend").frame(minHeight: NeoStyle.minHitTarget).contentShape(Rectangle())
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            NeoPillars(bars, hue: .rest, height: 150)
            HealthWords(change(from: shown[0], to: shown[last]))
        }
        .neoBlock()
    }

    /// Worked out from the whole years drawn on the bars, so the sentence and the graph agree.
    private func change(from first: (day: String, value: Double), to latest: (day: String, value: Double)) -> String {
        let years = Int(latest.value.rounded()) - Int(first.value.rounded()), since = BodyVitalReading.dayLabel(first.day)
        switch years {
        case 0:         return String(localized: "Lower is younger. No change since \(since).")
        case -1:        return String(localized: "Lower is younger. Down 1 year since \(since).")
        case 1:         return String(localized: "Lower is younger. Up 1 year since \(since).")
        case ..<0:      return String(localized: "Lower is younger. Down \(-years) years since \(since).")
        default:        return String(localized: "Lower is younger. Up \(years) years since \(since).")
        }
    }

    @ViewBuilder private var vitalityPart: some View {
        NeoSectionTitle("Vitality", note: String(localized: "Weekly"))
        if vitality.vitality != nil, vitality.bodyAge != nil {
            FitnessAgeVitality(reading: vitality, hue: .warm)
            HealthPair {
                trend("vitality", "Vitality trend")
                trend("body_age", "Body age trend")
            }
        } else {
            ComingSoon(what: loaded ? "A few more days and we can show your Vitality." : "Reading your Vitality…")
        }
    }

    private func trend(_ key: String, _ title: LocalizedStringKey) -> some View {
        FitnessAgeTrendLink(key: key) {
            HStack {
                Text(title).font(NeoStyle.name)
                Spacer(minLength: MovaMetrics.space1)
                Image(systemName: "chevron.right").font(NeoStyle.unit).accessibilityHidden(true)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .neoBlock(radius: NeoStyle.factRadius, padding: MovaMetrics.space4)
        }
    }
}

/// One mark per year of age. The band is the margin, the character stands on the fitness age.
private struct FitnessAgeRuler: View {
    let age: Double
    let yours: Int

    var body: some View {
        let band = Int(FitnessAgeFigures.band), mine = Int(age.rounded())
        let low = min(mine - band, yours - 1), high = max(mine + band, yours + 1)
        let count = high - low + 1
        let goose = NeoTopper.size(146), rail: CGFloat = 70
        GeometryReader { geo in
            let w = geo.size.width, step = w / CGFloat(count)
            let x = { (year: Int) -> CGFloat in (CGFloat(year - low) + 0.5) * step }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    let top = goose.height - 4, foot = top + rail - 6
                    ctx.fill(Path(roundedRect: CGRect(x: x(mine - band) - step / 2, y: top,
                                                      width: step * CGFloat(band * 2 + 1), height: rail),
                                  cornerRadius: NeoStyle.factRadius, style: .continuous),
                             with: .color(.white.opacity(0.6)))
                    for year in low...high {
                        let marked = year == mine || year == yours
                        let h: CGFloat = marked ? 58 : year % 5 == 0 ? 40 : 26
                        let bar = max(2, min(12, step * 0.6))
                        let color = year == mine ? NeoHue.rest.solid : year == yours ? NeoStyle.onScene
                            : NeoStyle.scene(.party).hill
                        ctx.fill(Path(roundedRect: CGRect(x: x(year) - bar / 2, y: foot - h, width: bar, height: h),
                                      cornerRadius: bar / 2), with: .color(color))
                    }
                }
                NeoTopper(mood: .party).frame(width: goose.width, height: goose.height)
                    .offset(x: min(w - goose.width, max(0, x(mine) - goose.width / 2)))
                if mine == yours {
                    Text("You, \(yours)").font(NeoStyle.name).frame(width: 84)
                        .position(x: min(w - 42, max(42, x(mine))), y: goose.height + rail + 10)
                } else {
                    let labels = HealthLayout.spread([x(mine), x(yours)], gap: 72, width: w)
                    Text("\(mine)").font(NeoStyle.cardTitle).frame(width: 72)
                        .position(x: labels[0], y: goose.height + rail + 10)
                    Text("You, \(yours)").font(NeoStyle.name).frame(width: 72)
                        .position(x: labels[1], y: goose.height + rail + 10)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .frame(height: goose.height + rail + 24)
    }
}
