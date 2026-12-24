import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Rows

/// An icon, a name with a line under it, and whatever belongs at the right.
struct TodayRow<Trailing: View>: View {
    let symbol: String
    let hue: NeoHue
    let title: Text
    let detail: Text?
    let trailing: Trailing

    init(_ symbol: String, hue: NeoHue, title: Text, detail: Text? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.hue = hue
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            NeoSpot(symbol, hue: hue)
            VStack(alignment: .leading, spacing: 2) {
                title.font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                detail?.font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

struct TodayChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(NeoStyle.label)
            .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
    }
}

struct TodayWorkoutRow: View {
    let workout: WorkoutRow
    let detail: String
    let effort: String

    var body: some View {
        TodayRow(sportSymbol(workout.sport), hue: .effort, title: Text(WorkoutSource.displaySport(workout.sport)),
                 detail: Text(detail)) {
            VStack(alignment: .trailing, spacing: 0) {
                Text(effort).font(NeoStyle.factNumber).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                Text("Effort").font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize()
        }
        .neoBlock(.effort, radius: NeoStyle.readingRadius, padding: 14)
    }
}

/// The 30-day step average, read only while the wearer has the card.
struct TodayStepsAverage: View {
    let day: String
    @EnvironmentObject private var repo: Repository
    @State private var result: RollingStepsAverage?
    @State private var resultDay: String?

    var body: some View {
        let current = resultDay == day ? result : nil
        NavigationLink(value: TabRoute.metricSourced(key: "steps", source: MetricCatalog.combinedStepsSource)) {
            TodayRow("figure.walk", hue: .effort, title: Text("30-day step average"),
                     detail: current.map { Text("\($0.observedDays) of 30 days") }) {
                NeoNumber(current?.mean.map {
                    $0.formatted(.number.locale(AppLanguage.activeLocale).precision(.fractionLength(0)))
                }, font: NeoStyle.factNumber).fixedSize()
            }
            .neoBlock(.effort, radius: NeoStyle.readingRadius, padding: 14)
        }
        .buttonStyle(LiquidPressStyle())
        .task(id: "\(day)|\(repo.refreshSeq)") {
            guard let start = RollingStepsAverage.startDay(ending: day) else { return }
            let readings = await repo.resolvedSteps(from: start, to: day)
            guard !Task.isCancelled else { return }
            result = RollingStepsAverage.calculate(readings: readings.values, ending: day)
            resultDay = day
        }
    }
}

// MARK: - Notices

/// A block that explains something: an icon, an optional heading and the words.
struct TodayNotice: View {
    let symbol: String
    let hue: NeoHue
    var title: String?
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            NeoSpot(symbol, hue: hue, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                if let title { Text(title).font(NeoStyle.cardTitle) }
                Text(text).font(NeoStyle.body)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .neoBlock(hue)
        .accessibilityElement(children: .combine)
    }
}

/// Its own small view, because `AppModel` changes once a second.
struct TodayHealthAlert: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let alert = model.healthAlert {
            TodayNotice(symbol: "exclamationmark.triangle.fill", hue: .warm, text: localizedHealthAlertCopy(alert))
        }
    }
}

/// The way back to a workout that is running.
struct TodayActiveWorkout: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        if let workout = ActiveWorkoutIndicatorModel.make(from: app.activeWorkout) {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    NeoSpot(sportSymbol(workout.sport), hue: .heart)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.isPaused ? "Paused" : "Workout in progress")
                            .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        Text(workout.sport).font(NeoStyle.name)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    clock(workout).font(NeoStyle.factNumber).monospacedDigit()
                        .multilineTextAlignment(.trailing).fixedSize()
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .accessibilityElement(children: .combine)
                Button {
                    StrandHaptic.selection.play()
                    router.openActiveWorkout()
                } label: {
                    Text("Return to workout").frame(maxWidth: .infinity)
                }
                .buttonStyle(NeoButtonStyle())
            }
            .neoBlock(.heart)
        }
    }

    /// Counted by the system, so nothing here is redrawn for the clock. Time spent paused is left out.
    private func clock(_ workout: ActiveWorkoutIndicatorModel) -> Text {
        if let paused = workout.pausedAt {
            return Text(ActiveWorkoutIndicatorModel.elapsed(since: workout.startedAt, pausedAt: paused,
                                                            pausedDuration: workout.pausedDuration, now: paused))
        }
        let from = workout.startedAt.addingTimeInterval(workout.pausedDuration)
        return Text(timerInterval: from...from.addingTimeInterval(7 * 86_400), countsDown: false)
    }
}

/// "Looks like a workout", when the wearer has asked for suggestions and one was found.
struct TodayDetectedWorkout: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(PuffinFlags.autoDetectWorkoutsKey) private var enabled = false
    @State private var candidate: DetectedWorkout?
    @State private var handled = false
    @State private var saving = false

    var body: some View {
        // Same anchor as AutoWorkoutCard: `.task` on an empty `Group` attaches to nothing, so while
        // `candidate` was nil the scan never ran and the card could never appear (upstream noop#2808).
        ZStack(alignment: .top) {
            Color.clear.frame(height: 0)
            if enabled, !handled, let found = candidate { card(found) }
        }
        .task(id: "\(repo.refreshSeq)-\(enabled)") {
            guard enabled else { candidate = nil; return }
            let next = await repo.autoDetectCandidate()
            // A new find may show even after the last one was answered.
            if next != candidate { handled = false }
            candidate = next
        }
    }

    private func card(_ found: DetectedWorkout) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                NeoSpot("figure.run", hue: .effort)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Looks like a workout").font(NeoStyle.cardTitle).accessibilityAddTraits(.isHeader)
                    Text(prompt(found)).font(NeoStyle.body)
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { dismiss(found) } label: {
                    Image(systemName: "xmark").font(NeoStyle.name).foregroundStyle(StrandPalette.textSecondary)
                        .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-MovaMetrics.space2)
                .accessibilityLabel("Dismiss this workout suggestion")
            }
            HStack(spacing: 10) {
                Button { save(found) } label: { Text("Save it").frame(maxWidth: .infinity) }
                    .buttonStyle(NeoButtonStyle())
                Button { dismiss(found) } label: { Text("Not a workout").frame(maxWidth: .infinity) }
                    .buttonStyle(NeoButtonStyle(filled: false))
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .disabled(saving)
        }
        .neoBlock(.effort)
        .accessibilityElement(children: .contain)
    }

    private func prompt(_ found: DetectedWorkout) -> String {
        let day = Date(timeIntervalSince1970: TimeInterval(found.startSec))
        let start = AppClock.hourMinute(unix: found.startSec), end = AppClock.hourMinute(unix: found.endSec)
        if Calendar.current.isDateInToday(day) {
            return String(localized: "Looks like a workout around \(start)-\(end) (avg HR \(found.avgBpm), \(found.durationMin) min). Save it?")
        }
        if Calendar.current.isDateInYesterday(day) {
            return String(localized: "Looks like a workout yesterday around \(start)-\(end) (avg HR \(found.avgBpm), \(found.durationMin) min). Save it?")
        }
        let date = day.formatted(.dateTime.day().month(.abbreviated).year().locale(AppLanguage.activeLocale))
        return String(localized: "Looks like a workout on \(date) around \(start)-\(end) (avg HR \(found.avgBpm), \(found.durationMin) min). Save it?")
    }

    private func save(_ found: DetectedWorkout) {
        saving = true
        handled = true
        Task {
            _ = await repo.saveDetectedWorkout(found)
            await repo.refresh()
            saving = false
        }
    }

    private func dismiss(_ found: DetectedWorkout) {
        repo.dismissDetectedSuggestion(found)
        handled = true
        candidate = nil
    }
}

// MARK: - Readiness

/// The app's reading of the day in words, with the longer explanation behind a tap.
struct TodaySynthesis: View {
    let greeting: String
    let word: String?
    let state: String
    let line: String
    /// Why calibration is not moving, when it isn't.
    let reason: String?
    let effortNote: String?
    let summary: String
    @Binding var expanded: Bool

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            NeoSectionTitle("Synthesis")
            block
        }
    }

    private var block: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } } label: {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                HStack(spacing: MovaMetrics.space2) {
                    Text(greeting).font(NeoStyle.cardTitle).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if let word { chip(word) }
                    chip(state)
                }
                Text(line).font(NeoStyle.body)
                if let reason { Text(reason).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary) }
                if let effortNote {
                    Text(effortNote).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                if expanded {
                    Text(LocalizedStringKey(summary)).font(NeoStyle.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                HStack(spacing: MovaMetrics.space1) {
                    Text(expanded ? "Show less" : "Show more")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                }
                .font(NeoStyle.label)
                .foregroundStyle(StrandPalette.textSecondary)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .neoBlock()
        }
        .buttonStyle(LiquidPressStyle())
    }

    private func chip(_ words: String) -> some View {
        Text(words).font(NeoStyle.label).lineLimit(1).fixedSize()
            .padding(.horizontal, MovaMetrics.space3).padding(.vertical, 6)
            .background(NeoHue.charge.pale, in: Capsule())
    }
}

// MARK: - Journal

/// The last seven days, filled where something was logged. Each day opens its own journal page.
struct TodayJournal: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @AppStorage(PuffinFlags.journalReminderKey) private var enabled = true
    /// nil while loading or after a failed read, so an empty week is never shown by mistake.
    @State private var logged: Set<String>?

    private struct Day: Identifiable {
        let back: Int, key: String, letter: String
        var id: Int { back }
    }

    private static func week() -> [Day] {
        let now = Date()
        return (0..<7).reversed().map { back in
            let date = Calendar.current.date(byAdding: .day, value: -back, to: now) ?? now
            return Day(back: back, key: Repository.localDayKey(date),
                       letter: date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)))
        }
    }

    var body: some View {
        Group {
            if enabled, let logged {
                VStack(spacing: MovaMetrics.space3) {
                    NeoSectionTitle("Journal")
                    block(logged)
                }
            }
        }
        .task(id: "\(repo.refreshSeq)-\(enabled)") {
            guard enabled else { logged = nil; return }
            let week = Self.week()
            logged = await repo.nativeJournalDays(from: week.first?.key ?? "", to: week.last?.key ?? "")
        }
    }

    private func block(_ logged: Set<String>) -> some View {
        let week = Self.week()
        let today = week.last.map { logged.contains($0.key) } ?? false
        let missed = week.contains { $0.back > 0 && !logged.contains($0.key) }
        return VStack(spacing: 14) {
            HStack(spacing: 0) {
                ForEach(week) { day in
                    Button { router.openJournal(day: day.back) } label: { face(day, logged.contains(day.key)) }
                        .buttonStyle(.plain)
                }
            }
            if today {
                Text(missed ? "Tap a day to catch up" : "Logged today").font(NeoStyle.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Button { router.openJournal() } label: {
                Text(today ? "Open journal" : "Log today").frame(maxWidth: .infinity)
            }
            .buttonStyle(NeoButtonStyle())
        }
        .neoBlock()
    }

    private func face(_ day: Day, _ isLogged: Bool) -> some View {
        VStack(spacing: 5) {
            Circle()
                .fill(isLogged ? StrandPalette.textPrimary : day.back == 0 ? Color.clear : NeoStyle.track)
                .overlay { if day.back == 0, !isLogged { Circle().strokeBorder(StrandPalette.textPrimary, lineWidth: 3) } }
                .frame(width: 38, height: 38)
            Text(day.letter).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.back == 0 ? "Today" : day.back == 1 ? "Yesterday" : "\(day.back) days ago")
        .accessibilityValue(isLogged ? "Logged" : "Not logged")
    }
}

// MARK: - Menstrual cycle

/// Shown to the same people, on the same settings, as the Mac's card.
struct TodayCycle: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(AppModel.cycleAwarenessKey) private var enabled = false
    @AppStorage(AppModel.cycleAwarenessHiddenKey) private var hidden = false
    @State private var starts: [String] = []
    @State private var showingTracker = false

    var body: some View {
        Group {
            if !hidden, profile.cycleAwarenessApplies || enabled || !starts.isEmpty {
                VStack(spacing: MovaMetrics.space3) {
                    NeoSectionTitle("Menstrual Cycle")
                    block
                }
            }
        }
        .task(id: repo.cycleTrackingSeq) {
            starts = await repo.periodStarts()
            if enabled, model.cyclePhase == nil { await model.refreshV5Signals() }
        }
        .sheet(isPresented: $showingTracker) {
            if let result = model.cyclePhase {
                CycleTrackerView(result: result, curve: model.cycleCurve)
            } else {
                ProgressView("Preparing cycle tracker…")
                    .task { await model.refreshV5Signals() }
                    .padding(MovaMetrics.screenPadding)
            }
        }
    }

    private var block: some View {
        let today = Repository.localDayKey(Date()), loggedToday = starts.contains(today)
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            if enabled {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.cyclePhase.map { phase($0.phase) } ?? String(localized: "Learning your pattern"))
                        .font(NeoStyle.number).foregroundStyle(StrandPalette.textPrimary)
                    if let result = model.cyclePhase, let low = result.cycleDayLow, let high = result.cycleDayHigh {
                        (low == high ? Text("~day \(low)") : Text("~day \(low)-\(high)"))
                            .font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            } else {
                Text("Log period starts locally and use them to anchor optional cycle estimates.")
                    .font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
            }
            ViewThatFits(in: .horizontal) {
                HStack { latestName; Spacer(minLength: MovaMetrics.space2); latestDay }
                VStack(alignment: .leading, spacing: 2) { latestName; latestDay }
            }
            HStack(spacing: 10) {
                Button { open() } label: {
                    Text(enabled ? "Open tracker" : "Set up cycle tracking").frame(maxWidth: .infinity)
                }
                .buttonStyle(NeoButtonStyle())
                if enabled {
                    Button { log(today) } label: {
                        Text(loggedToday ? "Logged today" : "Log today").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NeoButtonStyle(filled: false))
                    .disabled(loggedToday)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Label("This never leaves your device unless you export a backup yourself.", systemImage: "lock.fill")
                .font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .neoBlock(.breath)
        .accessibilityElement(children: .contain)
    }

    private var latestName: some View {
        Text("Latest period start").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
    }

    private var latestDay: some View {
        Text(starts.last.map(pretty) ?? String(localized: "No period starts logged yet."))
            .font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
    }

    private func open() {
        enabled = true
        model.cycleAwarenessEnabled = true
        Task {
            await model.refreshV5Signals()
            showingTracker = true
        }
    }

    private func log(_ today: String) {
        guard !starts.contains(today) else { return }
        Task {
            await repo.logPeriodStart(day: today)
            await model.refreshV5Signals()
        }
    }

    private func phase(_ phase: CyclePhaseEngine.Phase) -> String {
        switch phase {
        case .follicular:    return String(localized: "Follicular")
        case .periOvulatory: return String(localized: "Mid-cycle shift")
        case .luteal:        return String(localized: "Luteal")
        case .unknown:       return String(localized: "No clear pattern")
        case .learning:      return String(localized: "Learning your pattern")
        }
    }

    private func pretty(_ day: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: day)?.formatted(date: .abbreviated, time: .omitted) ?? day
    }
}

// MARK: - Added cards

struct TodayStressDay: View {
    let hours: [DaytimeStress.HourPoint]
    let maskedHours: Int

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Text("Stress through the day").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            if hours.contains(where: { $0.level != nil }) {
                DaytimeLoadLine(hours: hours)
            } else {
                Text("Calibrating").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            }
            if let masked = stressActivityMaskedHoursCaption(maskedHours) {
                Text(masked).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .neoBlock(.rest)
    }
}

/// Holds an added sleep card's place until there is a night to draw.
struct TodayWaitingCard: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            Text("Not enough nights yet.").font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
        }
        .neoBlock(.rest)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Strap and sources

/// Its own small view, because the strap's state changes once a second.
struct TodayStrapRow: View {
    @EnvironmentObject private var live: LiveState

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: live.charging == true && battery != nil ? "battery.100percent.bolt" : "battery.50percent")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .background(NeoStyle.track, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                (battery.map { Text("Strap \($0)") } ?? Text("Data sources")).font(NeoStyle.name)
                    .foregroundStyle(StrandPalette.textPrimary)
                if let history {
                    Text(history).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Sources").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
        }
        .neoBlock(.plain, radius: NeoStyle.readingRadius, padding: 16)
        .accessibilityElement(children: .combine)
    }

    /// The strap's own charge, and only while the strap is the device in use.
    private var battery: String? {
        guard live.connected, live.activeIsWhoop, let pct = live.batteryPct else { return nil }
        return LiquidStrapBatteryRow.batteryText(pct: pct, live: live)
    }

    private var history: String? {
        if live.backfilling {
            return live.syncChunksThisSession > 0
                ? String(localized: "Syncing… \(live.syncChunksThisSession) chunks") : String(localized: "Syncing…")
        }
        return live.lastSyncedAt.map { String(localized: "Synced \(relativeAgo($0))") }
    }
}
