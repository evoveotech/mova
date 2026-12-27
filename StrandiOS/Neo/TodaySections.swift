import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Words
//
// Everything Today says about a reading. `LiquidTodayView` resolves the figures and passes them in.

enum TodayText {
    static let noData = String(localized: "No data")
    static let learning = String(localized: "Learning your usual")

    static func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).locale(AppLanguage.activeLocale))
    }

    static func tenth(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
    }

    /// Where a value sits against the wearer's own learned range.
    static func usual(_ value: Double, _ range: ClosedRange<Double>, _ format: (Double) -> String) -> String {
        let low = format(range.lowerBound), high = format(range.upperBound)
        if value > range.upperBound { return String(localized: "Above usual, \(low) to \(high)") }
        if value < range.lowerBound { return String(localized: "Below usual, \(low) to \(high)") }
        return String(localized: "Usual \(low) to \(high)")
    }

    /// The average of the bars drawn, or nil when there are too few to call it one.
    static func average(_ values: [Double?], _ format: (Double) -> String) -> String? {
        let known = values.compactMap { $0 }
        guard known.count >= 2 else { return nil }
        let mean = format(known.reduce(0, +) / Double(known.count))
        return String(localized: "\(values.count) day average \(mean)")
    }

    static func stress(_ score: Double?, isToday: Bool) -> String {
        guard let score else { return String(localized: "Calibrating") }
        // The score is the latest one on record, so it says nothing about a day further back.
        guard isToday else { return String(localized: "Latest reading") }
        switch StressBand(score: score) {
        case .low: return String(localized: "Calm")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        }
    }

    /// How far a night's skin temperature was from the wearer's own.
    static func skin(deviation: Double?, showsDeviation: Bool, fahrenheit: Bool) -> String {
        if showsDeviation { return String(localized: "Compared with your usual") }
        guard let deviation, SkinTempDisplay.kind(of: deviation) == .deviation else { return learning }
        let size = SkinTempDisplay.numberString(deviation, kind: .deviation, fahrenheit: fahrenheit)
        if size.hasPrefix("+") { return String(localized: "\(String(size.dropFirst())) above usual") }
        if size.hasPrefix("-") { return String(localized: "\(String(size.dropFirst())) below usual") }
        return String(localized: "Same as usual")
    }

    static func effort(isToday: Bool) -> String {
        isToday ? String(localized: "So far") : String(localized: "All day")
    }

    static func night(isToday: Bool) -> String {
        isToday ? String(localized: "Last night") : String(localized: "That night")
    }

    static func workout(_ workout: WorkoutRow, distance system: UnitSystem) -> String {
        var parts: [String] = []
        if let metres = workout.distanceM, metres > 0 {
            parts.append(UnitFormatter.distanceFromMeters(metres, system: system))
        }
        let seconds = workout.durationS ?? Double(max(workout.endTs - workout.startTs, 0))
        parts.append(String(localized: "\(Int(seconds / 60)) min"))
        if let bpm = workout.avgHr { parts.append(String(localized: "\(bpm) bpm")) }
        if let kcal = workout.energyKcal { parts.append(String(localized: "\(Int(kcal.rounded())) kcal")) }
        return parts.joined(separator: ", ")
    }
}

enum TodayUnit {
    static let aMinute = String(localized: "a minute")
    static let ofThree = String(localized: "of 3")

    static func steps(_ average: String?, imported: Bool) -> String {
        imported ? String(localized: "From Apple Health") : average ?? String(localized: "Counted by your strap")
    }

    /// A small tile has no note, so its title says when the weight was typed in rather than measured.
    static func weightTitle(fromProfile: Bool) -> LocalizedStringKey { fromProfile ? "Profile weight" : "Weight" }

    static func weightNote(fromProfile: Bool) -> String {
        fromProfile ? String(localized: "From your profile") : String(localized: "Latest")
    }
}

// MARK: - Header

struct TodayHeader<Battery: View>: View {
    let date: String
    let title: String
    let avatar: Data?
    @Binding var picking: Bool
    @Binding var picked: Date
    let latest: Date
    /// The header-weather provider (`mova.todayHeaderWeather`, on by default). While its `line` is nil —
    /// toggle off, permission unsettled, offline — the sub-header simply stays on the date.
    @ObservedObject var weather: HeaderWeather
    let fahrenheit: Bool
    /// Rotation phase for the date/weather slot (~3s date, ~4s readout, repeat).
    @State private var showWeather = false
    let onProfile: () -> Void
    let onAdd: () -> Void
    let onCustomise: () -> Void
    @ViewBuilder let battery: Battery

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if showWeather, let w = weather.line {
                    Label(w.text(fahrenheit: fahrenheit), systemImage: w.symbol)
                        .labelStyle(.titleAndIcon)
                } else {
                    Text(date)
                }
            }
            .font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary).lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityHidden(true)
            HStack(spacing: MovaMetrics.space2) {
                Button { picking = true } label: {
                    HStack(spacing: MovaMetrics.space1) {
                        Text(title).font(NeoStyle.screenTitle)
                        Image(systemName: "chevron.down").font(NeoStyle.label)
                            .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.45)
                    .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("\(title). Tap to pick a day, swipe to change day.")
                .accessibilityValue(date)
                .popover(isPresented: $picking) {
                    DatePicker("", selection: $picked, in: ...latest, displayedComponents: [.date])
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .padding(MovaMetrics.space3)
                        .frame(minWidth: 320, minHeight: 360)
                        .presentationCompactAdaptation(.popover)
                }
                Button(action: onProfile) {
                    ProfileAvatarView(imageData: avatar, size: NeoStyle.minHitTarget)
                        .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                        .contentShape(Circle())
                }
                .nativeLiquidGlassCircleFinish()
                .buttonStyle(.plain)
                .accessibilityLabel("Profile and settings")
                NeoIconButton(symbol: "plus", label: "Quick actions", action: onAdd)
                battery
                NeoIconButton(symbol: "list.bullet", label: "Customize Today", action: onCustomise)
            }
        }
        .padding(.horizontal, MovaMetrics.space1)
        // The rotating slot: ~3s on the date, ~4s on the weather+place readout. `weather.start()`
        // doubles as the staleness check (re-fetches past ~30 min, no-ops while the toggle or
        // permission is off). Auto-cancelled when the header goes away.
        .task {
            var showing = false
            while !Task.isCancelled {
                weather.start()
                try? await Task.sleep(nanoseconds: showing ? 4_000_000_000 : 3_000_000_000)
                if Task.isCancelled { break }
                let next = !showing && HeaderWeather.isEnabled && weather.line != nil
                if next != showing {
                    withAnimation(.easeInOut(duration: 0.3)) { showWeather = next }
                    showing = next
                }
            }
        }
    }
}

/// Live sessions, for when the character's own button is offering something else.
struct TodaySessionRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TodayRow("shield.lefthalf.filled", hue: .charge, title: Text("Start session"),
                     detail: Text("Your strap buzzes when you drift off today's effort.")) { TodayChevron() }
                .neoBlock(.plain, radius: NeoStyle.readingRadius, padding: 14)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("Start a live session. Silent strap coaching against today's Charge.")
    }
}

// MARK: - Sections

/// `Probe` measures the card alone, so day swipes that start on the graph can be left to it.
struct TodayHeartSection<Probe: View>: View {
    let day: TodayHeartDay
    let resting: Double?
    let isToday: Bool
    @ViewBuilder let probe: Probe

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            NeoSectionTitle("Heart")
            NavigationLink(value: TabRoute.fullDayChart) {
                TodayHeartBlock(day: day, resting: resting, isToday: isToday)
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityHint("Opens the full-day heart rate timeline")
            .background { probe }
        }
    }
}

struct TodayVitalsSection: View {
    let heart: [TodayReading]
    let night: [TodayReading]
    /// The heart pair follows straight on from the Heart block unless the wearer has moved it.
    let titled: Bool
    let note: String?

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            if titled { NeoSectionTitle("Recovery vitals") }
            TodayGrid(heart)
            NeoSectionTitle("Body") { if let note { Text(note) } }
            TodayGrid(night)
        }
    }
}

struct TodayMetricsSection: View {
    let readings: [TodayReading]
    let isActivity: Bool
    /// Names the window the tiles' bars cover, only when the wearer has chosen one.
    let trend: String?
    /// The link moves under the workouts when they follow straight on.
    let linksToAll: Bool
    let onEdit: () -> Void

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            NeoSectionTitle(isActivity ? "Activity" : "Key metrics") {
                HStack(spacing: MovaMetrics.space3) {
                    if let trend { Text(trend) }
                    TodayEditButton(label: "Edit Key Metrics", action: onEdit)
                }
            }
            TodayGrid(readings)
            if linksToAll { TodayLink(title: "Show all metrics", route: .metricExplorer) }
        }
    }
}

struct TodayWorkoutsSection: View {
    let workouts: [WorkoutRow]
    let titled: Bool
    let linksToMetrics: Bool
    let distance: UnitSystem
    let effort: (Double?) -> String

    var body: some View {
        VStack(spacing: 10) {
            if titled { NeoSectionTitle("Workouts") }
            ForEach(Array(workouts.enumerated()), id: \.offset) { _, workout in
                NavigationLink(value: TabRoute.workouts) {
                    TodayWorkoutRow(workout: workout, detail: TodayText.workout(workout, distance: distance),
                                    effort: effort(workout.strain))
                }
                .buttonStyle(LiquidPressStyle())
            }
            if workouts.isEmpty {
                NavigationLink(value: TabRoute.workouts) {
                    TodayRow("figure.run", hue: .effort, title: Text("No workouts yet")) { TodayChevron() }
                        .neoBlock(.effort, radius: NeoStyle.readingRadius, padding: 14)
                }
                .buttonStyle(LiquidPressStyle())
            }
            HStack(spacing: 10) {
                TodayLink(title: "All workouts", route: .workouts)
                if linksToMetrics { TodayLink(title: "Show all metrics", route: .metricExplorer) }
            }
        }
    }
}

struct TodayCardsSection: View {
    let plan: TodayPlan
    let day: String
    let reading: (TodayReading.Kind) -> TodayReading
    let onEdit: () -> Void
    let onCoach: () -> Void

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            NeoSectionTitle(plan.cardsAreLongTerm ? "Long term" : "Your cards") {
                TodayEditButton(label: "Edit your cards", action: onEdit)
            }
            if plan.cardsAreLongTerm {
                TodayGrid(plan.longTermKinds.map(reading), columns: 3) { TodayFact(reading: $0) }
                if plan.cards.contains(.fitnessAge) || plan.cards.contains(.vo2max) {
                    Text("Fitness age and VO₂ max are estimates, updated weekly.")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, MovaMetrics.space1)
                }
            } else {
                ForEach(Array(plan.cardGroups.enumerated()), id: \.offset) { _, group in
                    switch group {
                    case .tiles(let kinds): TodayGrid(kinds.map(reading))
                    case .row(.stepsAverage30): TodayStepsAverage(day: day)
                    case .row(.coach):
                        Button(action: onCoach) { row(.coach, .rest) }.buttonStyle(LiquidPressStyle())
                    case .row(let card):
                        NavigationLink(value: TabRoute.coupled) { row(card, .charge) }.buttonStyle(LiquidPressStyle())
                    }
                }
            }
        }
    }

    private func row(_ card: DashboardCard, _ hue: NeoHue) -> some View {
        TodayRow(card.icon, hue: hue, title: Text(card.title), detail: Text(card.subtitle)) { TodayChevron() }
            .neoBlock(hue, radius: NeoStyle.readingRadius, padding: 14)
    }
}
